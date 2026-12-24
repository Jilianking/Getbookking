/**
 * Phones that receive notifications: users/{uid}/deviceTokens/{hash}, saved by the iPhone app
 * (PushNotificationManager.swift) with `token` and `updatedAt`. All notification sending goes
 * through here, so phones that should no longer get any are dropped in one place.
 */

const admin = require("firebase-admin");
const { unreadBadgeFor } = require("./unreadBadge");

const FCM_CHUNK_SIZE = 500;
/** Auth looks up at most 100 people per call. */
const AUTH_CHUNK_SIZE = 100;

/** Codes that mean this phone's token will never work again (app deleted, signed out, replaced). */
const DEAD_TOKEN_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
]);

/**
 * When each person's earlier sign-ins stopped counting (a password change), in ms. Someone who
 * can't be looked up is left out: a failed lookup must never silence a shop's notifications.
 */
async function signInCutoffs(uids) {
  const cutoffs = new Map();
  for (let i = 0; i < uids.length; i += AUTH_CHUNK_SIZE) {
    const chunk = uids.slice(i, i + AUTH_CHUNK_SIZE);
    try {
      // eslint-disable-next-line no-await-in-loop
      const { users } = await admin.auth().getUsers(chunk.map((uid) => ({ uid })));
      users.forEach((user) => {
        const ms = Date.parse(user.tokensValidAfterTime || "");
        if (Number.isFinite(ms)) cutoffs.set(user.uid, ms);
      });
    } catch (e) {
      console.warn("deviceTokens sign-in lookup failed", e.message || e);
    }
  }
  return cutoffs;
}

/**
 * Removes saved phones. Each delete only applies to the version that was read, so a phone that
 * signed in again in the meantime stays on the list.
 */
async function removeDevices(records, reason) {
  if (!records.length) return;
  const results = await Promise.allSettled(
    records.map((r) => r.ref.delete({ lastUpdateTime: r.updateTime }))
  );
  const removed = results.filter((r) => r.status === "fulfilled").length;
  console.log("deviceTokens removed", { reason, removed, kept: records.length - removed });
}

/**
 * The phones to notify for these people, one entry per token:
 * [{ token, records: [{ ref, updateTime }] }].
 * The app only saves a phone after checking its sign-in is still good, so a phone last saved
 * before a password change belongs to a sign-in that no longer counts.
 */
async function collectDevices(uids) {
  const uniqueUids = [...new Set((uids || []).filter(Boolean))];
  if (!uniqueUids.length) return [];

  const snaps = await Promise.all(
    uniqueUids.map((uid) =>
      admin.firestore().collection("users").doc(uid).collection("deviceTokens").get()
    )
  );
  const withPhones = uniqueUids.filter((_, i) => !snaps[i].empty);
  if (!withPhones.length) return [];
  const cutoffs = await signInCutoffs(withPhones);

  const byToken = new Map();
  const signedOut = [];
  snaps.forEach((snap, i) => {
    const cutoff = cutoffs.get(uniqueUids[i]);
    snap.forEach((doc) => {
      const data = doc.data() || {};
      const { token, updatedAt } = data;
      if (!token || typeof token !== "string") return;
      const record = { ref: doc.ref, updateTime: doc.updateTime };
      const savedMs = updatedAt && typeof updatedAt.toMillis === "function" ? updatedAt.toMillis() : null;
      if (cutoff !== undefined && savedMs !== null && savedMs < cutoff) {
        signedOut.push(record);
        return;
      }
      const entry = byToken.get(token) || { token, uid: uniqueUids[i], records: [] };
      entry.records.push(record);
      byToken.set(token, entry);
    });
  });
  await removeDevices(signedOut, "password changed");
  return [...byToken.values()];
}

/**
 * Sends one notification to every phone, then drops the phones that no longer exist. Each phone
 * is told the number to show on the app icon: that person's unread conversations plus new
 * requests. `opts.minBadge` is the least it may show (a push about something new is at least 1,
 * even if the new item isn't saved yet); `opts.badge === false` leaves the icon alone.
 */
async function sendToDevices(devices, { title, body, data }, label, opts) {
  const list = devices || [];
  const options = opts || {};
  const badges = new Map();
  if (options.badge !== false) {
    const uids = [...new Set(list.map((d) => d.uid).filter(Boolean))];
    const counts = await Promise.all(uids.map((uid) => unreadBadgeFor(uid)));
    uids.forEach((uid, n) => {
      if (counts[n] === null) return;
      badges.set(uid, Math.max(counts[n], options.minBadge || 0));
    });
  }
  for (let i = 0; i < list.length; i += FCM_CHUNK_SIZE) {
    const chunk = list.slice(i, i + FCM_CHUNK_SIZE);
    try {
      const messages = chunk.map((d) => {
        const aps = { alert: { title, body }, sound: "default" };
        if (badges.has(d.uid)) aps.badge = badges.get(d.uid);
        return {
          token: d.token,
          notification: { title, body },
          data: data || {},
          apns: { headers: { "apns-priority": "10" }, payload: { aps } },
        };
      });
      // eslint-disable-next-line no-await-in-loop
      const result = await admin.messaging().sendEach(messages);
      const dead = [];
      const failures = {};
      result.responses.forEach((r, n) => {
        if (r.success) return;
        const code = (r.error && r.error.code) || "unknown";
        if (DEAD_TOKEN_CODES.has(code)) dead.push(...chunk[n].records);
        else failures[code] = (failures[code] || 0) + 1;
      });
      if (Object.keys(failures).length) console.error(`${label} FCM failures`, failures);
      // eslint-disable-next-line no-await-in-loop
      await removeDevices(dead, "no longer registered");
    } catch (e) {
      console.error(`${label} FCM error`, e);
    }
  }
}

/**
 * Sign-up on the phone saves it under a guest login, then adds the password. That password is not
 * a change that should cut the phone off, so its saved time is moved past it.
 */
async function keepDevicesAfterSignup(uid) {
  try {
    const snap = await admin.firestore().collection("users").doc(uid).collection("deviceTokens").get();
    await Promise.all(
      snap.docs.map((doc) =>
        doc.ref.update({ updatedAt: admin.firestore.FieldValue.serverTimestamp() })
      )
    );
  } catch (e) {
    console.warn("keepDevicesAfterSignup", e.message || e);
  }
}

module.exports = { collectDevices, sendToDevices, keepDevicesAfterSignup };
