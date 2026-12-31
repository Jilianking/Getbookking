/**
 * Instagram DMs (Instagram API with Instagram login).
 *
 * One Meta app. Each business, and each Studio/Shop teammate, connects their own
 * professional Instagram. Tokens stay in Firestore and are never returned to the app.
 *
 * Webhook (subscribe in the Meta dashboard only after this is deployed):
 *   https://us-central1-<PROJECT>.cloudfunctions.net/metaInstagramWebhook
 * OAuth redirect (save under Business login settings):
 *   https://us-central1-<PROJECT>.cloudfunctions.net/instagramOAuthCallback
 *
 * Secrets (set locally; do not paste them into chat):
 *   firebase functions:secrets:set META_APP_SECRET
 *   firebase functions:secrets:set META_INSTAGRAM_APP_SECRET
 *   firebase functions:secrets:set META_WEBHOOK_VERIFY_TOKEN
 */

const functions = require("firebase-functions");
const { defineSecret } = require("firebase-functions/params");
const admin = require("firebase-admin");
const crypto = require("crypto");
const sms = require("./sms");

const metaAppSecret = defineSecret("META_APP_SECRET");
const metaInstagramAppSecret = defineSecret("META_INSTAGRAM_APP_SECRET");
const metaWebhookVerifyToken = defineSecret("META_WEBHOOK_VERIFY_TOKEN");

/** Instagram app id on the Get Bookking Meta app (public). */
const IG_APP_ID = "1646058753784138";
const IG_SCOPES = "instagram_business_basic,instagram_business_manage_messages";
const GRAPH = "https://graph.instagram.com";
const WINDOW_MS = 24 * 60 * 60 * 1000;
/** Webhook fields each connected account subscribes to (messaging_seen = read receipts). */
const SUBSCRIBED_FIELDS = "messages,messaging_seen";
const STATE_TTL_MS = 15 * 60 * 1000;
const REGION = "us-central1";

const PAID_OWNER_MESSAGE =
  "Your free trial includes the website builder. Start your paid Get Bookking plan to connect Instagram.";
const PAID_MEMBER_MESSAGE =
  "Instagram messages unlock on a paid plan. Ask the business owner to subscribe.";
const WINDOW_CLOSED_MESSAGE =
  "Instagram only allows a reply within 24 hours of their last message.";

function getDb() {
  return admin.firestore();
}

function projectId() {
  return (
    process.env.GCLOUD_PROJECT ||
    process.env.GCP_PROJECT ||
    "test-app-96812"
  );
}

function functionUrl(name) {
  return `https://${REGION}-${projectId()}.cloudfunctions.net/${name}`;
}

function redirectUri() {
  return functionUrl("instagramOAuthCallback");
}

function secretValue(param) {
  try {
    return (param.value() || "").toString().trim();
  } catch (_) {
    return "";
  }
}

function instagramSecret() {
  return secretValue(metaInstagramAppSecret) || secretValue(metaAppSecret);
}

function signatureSecrets() {
  const out = [];
  const ig = secretValue(metaInstagramAppSecret);
  const app = secretValue(metaAppSecret);
  if (ig) out.push(ig);
  if (app && app !== ig) out.push(app);
  return out;
}

function planOf(tenant) {
  const p = ((tenant && tenant.subscriptionPlan) || "solo").toString().trim().toLowerCase();
  if (p === "studio" || p === "shop") return p;
  if (
    p === "charter" ||
    p === "charters" ||
    p === "boat" ||
    p === "fishing" ||
    p === "boating"
  ) {
    return "charter";
  }
  return "solo";
}

function allowsPersonalInstagram(plan) {
  return plan === "studio" || plan === "shop";
}

function timingSafeEqualString(a, b) {
  const left = Buffer.from(String(a));
  const right = Buffer.from(String(b));
  if (left.length !== right.length) return false;
  return crypto.timingSafeEqual(left, right);
}

function signState(payload, secret) {
  const body = Buffer.from(JSON.stringify(payload), "utf8").toString("base64url");
  const sig = crypto.createHmac("sha256", secret).update(body).digest("base64url");
  return `${body}.${sig}`;
}

function readState(token, secret) {
  const raw = (token || "").toString().trim();
  const dot = raw.indexOf(".");
  if (dot <= 0 || !secret) return null;
  const body = raw.slice(0, dot);
  const sig = raw.slice(dot + 1);
  const expected = crypto.createHmac("sha256", secret).update(body).digest("base64url");
  if (!timingSafeEqualString(sig, expected)) return null;
  try {
    const payload = JSON.parse(Buffer.from(body, "base64url").toString("utf8"));
    if (!payload || typeof payload !== "object") return null;
    if (!payload.exp || Number(payload.exp) < Date.now()) return null;
    return payload;
  } catch (_) {
    return null;
  }
}

function hubParam(req, name) {
  const q = req.query || {};
  if (q[`hub.${name}`] != null) return String(q[`hub.${name}`]);
  if (q.hub && q.hub[name] != null) return String(q.hub[name]);
  return "";
}

function verifyHubSignature(rawBody, header) {
  const sig = (header || "").toString().trim();
  if (!sig.startsWith("sha256=")) return false;
  const hex = sig.slice("sha256=".length).trim().toLowerCase();
  const secrets = signatureSecrets();
  if (!secrets.length || !rawBody) return false;
  for (const secret of secrets) {
    const expected = crypto.createHmac("sha256", secret).update(rawBody).digest("hex");
    if (timingSafeEqualString(expected, hex)) return true;
  }
  return false;
}

function htmlPage(title, message) {
  const esc = (s) =>
    String(s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;");
  return `<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(
    title
  )}</title></head><body style="font-family:-apple-system,BlinkMacSystemFont,sans-serif;padding:32px;color:#2C2018"><h1 style="font-size:22px">${esc(
    title
  )}</h1><p>${esc(message)}</p></body></html>`;
}

function graphErrorMessage(json, fallback) {
  if (!json || typeof json !== "object") return fallback;
  if (json.error && json.error.message) return String(json.error.message);
  if (json.error_message) return String(json.error_message);
  return fallback;
}

async function readJson(res) {
  const text = await res.text();
  try {
    return JSON.parse(text);
  } catch (_) {
    return { error_message: text.slice(0, 300) };
  }
}

function eventMs(raw) {
  const n = Number(raw);
  if (!Number.isFinite(n) || n <= 0) return Date.now();
  return n < 1e12 ? Math.round(n * 1000) : Math.round(n);
}

function threadIdFor(igUserId, scopedUserId) {
  return `ig:${igUserId}:${scopedUserId}`;
}

function logDocId(mid) {
  const raw = (mid || "").toString().trim();
  if (!raw) return null;
  const cleaned = raw.replace(/[^A-Za-z0-9_-]/g, "_").slice(0, 700);
  return cleaned || null;
}

function displayHandle(username) {
  const handle = (username || "").toString().trim().replace(/^@/, "");
  return handle ? `@${handle}` : "";
}

async function loadCaller(uid) {
  const userSnap = await getDb().collection("users").doc(uid).get();
  if (!userSnap.exists) {
    throw new functions.https.HttpsError("not-found", "User profile not found.");
  }
  const userData = userSnap.data() || {};
  const tenantId = (userData.tenantId || "").toString().trim();
  if (!tenantId) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      "No business is linked to this account."
    );
  }
  const tenantSnap = await getDb().collection("tenants").doc(tenantId).get();
  if (!tenantSnap.exists) {
    throw new functions.https.HttpsError("not-found", "Business not found.");
  }
  const tenant = tenantSnap.data() || {};
  const isOwner = tenant.ownerUid === uid;
  let ownerUserData = userData;
  if (!isOwner && tenant.ownerUid) {
    const ownerSnap = await getDb().collection("users").doc(tenant.ownerUid).get();
    if (ownerSnap.exists) ownerUserData = ownerSnap.data() || {};
  }
  const accessRole = isOwner
    ? "owner"
    : (userData.accessRole || userData.role || "member").toString().trim().toLowerCase();
  return {
    uid,
    tenantId,
    tenant,
    userData,
    ownerUserData,
    isOwner,
    accessRole,
    plan: planOf(tenant),
  };
}

function assertPaid(caller, memberFacing) {
  if (sms.tenantHasPaidSubscription(caller.tenant, caller.ownerUserData)) return;
  throw new functions.https.HttpsError(
    "failed-precondition",
    memberFacing && !caller.isOwner ? PAID_MEMBER_MESSAGE : PAID_OWNER_MESSAGE
  );
}

function accountRef(caller, scope) {
  if (scope === "member") {
    return getDb().collection("users").doc(caller.uid);
  }
  return getDb().collection("tenants").doc(caller.tenantId);
}

async function findInstagramAccount(igUserId) {
  const id = (igUserId || "").toString().trim();
  if (!id) return null;
  const tenantSnap = await getDb()
    .collection("tenants")
    .where("igUserId", "==", id)
    .limit(1)
    .get();
  if (!tenantSnap.empty) {
    const doc = tenantSnap.docs[0];
    const tenant = doc.data() || {};
    return {
      tenantId: doc.id,
      tenant,
      account: tenant,
      assignedMemberUid: "",
      smsLineScope: "tenant",
    };
  }
  const userSnap = await getDb()
    .collection("users")
    .where("igUserId", "==", id)
    .limit(1)
    .get();
  if (userSnap.empty) return null;
  const userDoc = userSnap.docs[0];
  const user = userDoc.data() || {};
  const tenantId = (user.tenantId || "").toString().trim();
  if (!tenantId) return null;
  const memberTenantSnap = await getDb().collection("tenants").doc(tenantId).get();
  return {
    tenantId,
    tenant: memberTenantSnap.exists ? memberTenantSnap.data() || {} : {},
    account: user,
    assignedMemberUid: userDoc.id,
    smsLineScope: "member",
  };
}

async function claimIgAccount(igUserId, claim) {
  const ref = getDb().collection("igAccounts").doc(igUserId);
  await getDb().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (snap.exists) {
      const cur = snap.data() || {};
      const same =
        claim.scope === "tenant"
          ? cur.scope === "tenant" && cur.tenantId === claim.tenantId
          : cur.scope === "member" && cur.uid === claim.uid;
      if (!same) {
        throw new functions.https.HttpsError(
          "already-exists",
          "That Instagram account is already connected to another Get Bookking login."
        );
      }
    }
    tx.set(ref, {
      tenantId: claim.tenantId,
      uid: claim.uid,
      scope: claim.scope,
      username: claim.username || "",
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  });
}

async function releaseIgAccount(igUserId, claim) {
  const id = (igUserId || "").toString().trim();
  if (!id) return;
  const ref = getDb().collection("igAccounts").doc(id);
  const snap = await ref.get();
  if (!snap.exists) return;
  const cur = snap.data() || {};
  const same =
    claim.scope === "tenant"
      ? cur.scope === "tenant" && cur.tenantId === claim.tenantId
      : cur.scope === "member" && cur.uid === claim.uid;
  if (same) await ref.delete();
}

async function exchangeCode(code) {
  const secret = instagramSecret();
  if (!secret) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      "Instagram is not configured yet."
    );
  }
  const body = new URLSearchParams({
    client_id: IG_APP_ID,
    client_secret: secret,
    grant_type: "authorization_code",
    redirect_uri: redirectUri(),
    code: code.toString(),
  });
  const res = await fetch("https://api.instagram.com/oauth/access_token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body,
  });
  const json = await readJson(res);
  if (!res.ok || !json.access_token) {
    throw new Error(graphErrorMessage(json, "Instagram did not return a token."));
  }
  return json.access_token.toString();
}

async function exchangeLongLived(shortToken) {
  const secret = instagramSecret();
  const url = new URL(`${GRAPH}/access_token`);
  url.searchParams.set("grant_type", "ig_exchange_token");
  url.searchParams.set("client_secret", secret);
  url.searchParams.set("access_token", shortToken);
  const res = await fetch(url);
  const json = await readJson(res);
  if (!res.ok || !json.access_token) {
    throw new Error(graphErrorMessage(json, "Instagram did not return a long-lived token."));
  }
  const expiresIn = Number(json.expires_in);
  return {
    token: json.access_token.toString(),
    expiresIn: Number.isFinite(expiresIn) && expiresIn > 0 ? expiresIn : 60 * 24 * 60 * 60,
  };
}

async function refreshLongLived(token) {
  const url = new URL(`${GRAPH}/refresh_access_token`);
  url.searchParams.set("grant_type", "ig_refresh_token");
  url.searchParams.set("access_token", token);
  const res = await fetch(url);
  const json = await readJson(res);
  if (!res.ok || !json.access_token) {
    const err = new Error(graphErrorMessage(json, "Could not refresh the Instagram token."));
    err.graph = json;
    throw err;
  }
  const expiresIn = Number(json.expires_in);
  return {
    token: json.access_token.toString(),
    expiresIn: Number.isFinite(expiresIn) && expiresIn > 0 ? expiresIn : 60 * 24 * 60 * 60,
  };
}

async function fetchMe(token) {
  const url = new URL(`${GRAPH}/v21.0/me`);
  url.searchParams.set("fields", "user_id,username");
  url.searchParams.set("access_token", token);
  const res = await fetch(url);
  const json = await readJson(res);
  if (!res.ok) {
    throw new Error(graphErrorMessage(json, "Instagram did not return the account."));
  }
  const igUserId = (json.user_id || json.id || "").toString().trim();
  const username = (json.username || "").toString().trim().replace(/^@/, "");
  if (!igUserId) {
    throw new Error("Instagram did not return an account id.");
  }
  return { igUserId, username };
}

async function fetchScopedProfile(scopedUserId, token) {
  try {
    const url = new URL(`${GRAPH}/v21.0/${encodeURIComponent(scopedUserId)}`);
    url.searchParams.set("fields", "username,name");
    url.searchParams.set("access_token", token);
    const res = await fetch(url, { signal: AbortSignal.timeout(2500) });
    if (!res.ok) return null;
    const json = await readJson(res);
    return {
      username: (json.username || "").toString().trim().replace(/^@/, ""),
      name: (json.name || "").toString().trim(),
    };
  } catch (_) {
    return null;
  }
}

async function subscribeMessages(token) {
  const url = new URL(`${GRAPH}/v21.0/me/subscribed_apps`);
  url.searchParams.set("subscribed_fields", SUBSCRIBED_FIELDS);
  url.searchParams.set("access_token", token);
  const res = await fetch(url, { method: "POST" });
  const json = await readJson(res);
  if (!res.ok || json.success === false) {
    throw new Error(graphErrorMessage(json, "Instagram did not turn on message delivery."));
  }
}

async function unsubscribeMessages(token) {
  if (!token) return;
  try {
    const url = new URL(`${GRAPH}/v21.0/me/subscribed_apps`);
    url.searchParams.set("access_token", token);
    await fetch(url, { method: "DELETE" });
  } catch (e) {
    console.warn("unsubscribeMessages", e.message || e);
  }
}

function clearedIgFields() {
  const del = admin.firestore.FieldValue.delete();
  return {
    igStatus: "off",
    igUserId: del,
    igUsername: del,
    igToken: del,
    igTokenExpiresAt: del,
    igConnectedAt: del,
    igConnectedByUid: del,
    igProvisionError: del,
    igDisconnectedAt: admin.firestore.FieldValue.serverTimestamp(),
  };
}

async function maybeRefreshAccount(docRef, data) {
  const token = ((data && data.igToken) || "").toString().trim();
  if (!token) return data;
  const exp = data.igTokenExpiresAt;
  const expMs = exp && typeof exp.toMillis === "function" ? exp.toMillis() : 0;
  const refreshAfter = Date.now() + 10 * 24 * 60 * 60 * 1000;
  if (expMs && expMs > refreshAfter) return data;
  try {
    const refreshed = await refreshLongLived(token);
    const expiresAt = admin.firestore.Timestamp.fromMillis(
      Date.now() + refreshed.expiresIn * 1000
    );
    await docRef.set(
      {
        igToken: refreshed.token,
        igTokenExpiresAt: expiresAt,
        igStatus: "connected",
        igProvisionError: admin.firestore.FieldValue.delete(),
      },
      { merge: true }
    );
    return { ...data, igToken: refreshed.token, igTokenExpiresAt: expiresAt, igStatus: "connected" };
  } catch (e) {
    const graphCode = e.graph && e.graph.error && e.graph.error.code;
    if (graphCode === 190) {
      await docRef.set(
        {
          igStatus: "expired",
          igProvisionError: "Instagram login expired. Connect again.",
        },
        { merge: true }
      );
    }
    console.warn("maybeRefreshAccount", e.message || e);
    return data;
  }
}

function assertScope(caller, scope) {
  if (scope === "tenant") {
    if (!caller.isOwner) {
      throw new functions.https.HttpsError(
        "permission-denied",
        "Only the business owner can connect the business Instagram."
      );
    }
    return;
  }
  if (scope !== "member") {
    throw new functions.https.HttpsError("invalid-argument", "Unknown Instagram connection.");
  }
  if (caller.isOwner) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      "Connect the business Instagram from Messaging. Personal Instagram is for teammates."
    );
  }
  if (!allowsPersonalInstagram(caller.plan)) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      "Personal Instagram is available on Studio and Shop."
    );
  }
}

const runtimeSecrets = [metaAppSecret, metaInstagramAppSecret, metaWebhookVerifyToken];

const metaInstagramWebhook = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets, timeoutSeconds: 120, memory: "512MB" })
  .https.onRequest(async (req, res) => {
    if (req.method === "GET") {
      const mode = hubParam(req, "mode");
      const token = hubParam(req, "verify_token");
      const challenge = hubParam(req, "challenge");
      const expected = secretValue(metaWebhookVerifyToken);
      if (!expected) {
        console.warn("metaInstagramWebhook: META_WEBHOOK_VERIFY_TOKEN is not set");
        res.status(403).send("Forbidden");
        return;
      }
      if (mode === "subscribe" && token && timingSafeEqualString(token, expected)) {
        res.status(200).type("text/plain").send(challenge);
        return;
      }
      res.status(403).send("Forbidden");
      return;
    }

    if (req.method !== "POST") {
      res.status(405).send("Method Not Allowed");
      return;
    }

    const rawBody = req.rawBody;
    if (!verifyHubSignature(rawBody, req.headers["x-hub-signature-256"])) {
      console.warn("metaInstagramWebhook: invalid signature");
      res.status(403).send("Forbidden");
      return;
    }

    let body = req.body;
    if (!body || typeof body !== "object") {
      try {
        body = JSON.parse(rawBody.toString("utf8"));
      } catch (_) {
        res.status(200).send("ok");
        return;
      }
    }
    if ((body.object || "").toString() !== "instagram") {
      res.status(200).send("ok");
      return;
    }

    try {
      const entries = Array.isArray(body.entry) ? body.entry : [];
      for (const entry of entries) {
        // eslint-disable-next-line no-await-in-loop
        await handleWebhookEntry(entry);
      }
    } catch (e) {
      console.error("metaInstagramWebhook", e);
      res.status(500).send("error");
      return;
    }
    res.status(200).send("ok");
  });

async function handleWebhookEntry(entry) {
  const igUserId = ((entry && entry.id) || "").toString().trim();
  const messaging = entry && Array.isArray(entry.messaging) ? entry.messaging : [];
  if (!igUserId || !messaging.length) return;
  const located = await findInstagramAccount(igUserId);
  if (!located) {
    console.warn("metaInstagramWebhook: unknown ig user", igUserId);
    return;
  }
  const token = ((located.account && located.account.igToken) || "").toString().trim();
  for (const event of messaging) {
    // eslint-disable-next-line no-await-in-loop
    await handleMessagingEvent(located, igUserId, token, event);
  }
}

function tenantCol(tenantId, name) {
  return getDb().collection("tenants").doc(tenantId).collection(name);
}

/** The client read the shop's messages (messaging_seen). Shows "Seen 2:14 PM" in the app. */
async function handleSeenEvent(located, igUserId, event) {
  const customerId = ((event.sender && event.sender.id) || "").toString().trim();
  if (!customerId || customerId === igUserId) return;
  const at = admin.firestore.Timestamp.fromMillis(eventMs(event.timestamp));
  const mid = ((event.read && event.read.mid) || "").toString().trim();
  const threadRef = tenantCol(located.tenantId, "smsThreads").doc(threadIdFor(igUserId, customerId));
  try {
    const patch = { igClientSeenAt: at };
    if (mid) patch.igClientSeenMid = mid;
    await threadRef.update(patch);
  } catch (e) {
    // No conversation yet (or it was removed): nothing to mark.
    if (e && e.code !== 5) console.warn("instagram seen", e.message || e);
  }
}

/** The client unsent a message: keep the bubble, drop what it said. */
async function handleUnsend(located, igUserId, event, message) {
  const logId = logDocId(message.mid);
  if (!logId) return;
  const logRef = tenantCol(located.tenantId, "smsLog").doc(logId);
  const snap = await logRef.get();
  if (!snap.exists) return;
  const log = snap.data() || {};
  await deleteInstagramMediaCopies(located.tenantId, log.mediaUrls);
  const del = admin.firestore.FieldValue.delete();
  await logRef.set(
    {
      igUnsent: true,
      igUnsentAt: admin.firestore.Timestamp.fromMillis(eventMs(event.timestamp)),
      body: "",
      mediaUrls: del,
      mediaKinds: del,
      igShare: del,
    },
    { merge: true }
  );
  const threadId = (log.threadId || "").toString();
  if (!threadId) return;
  const threadRef = tenantCol(located.tenantId, "smsThreads").doc(threadId);
  const threadSnap = await threadRef.get();
  if (!threadSnap.exists) return;
  const thread = threadSnap.data() || {};
  const lastAt = thread.lastMessageAt && thread.lastMessageAt.toMillis ? thread.lastMessageAt.toMillis() : 0;
  const logAt = log.createdAt && log.createdAt.toMillis ? log.createdAt.toMillis() : -1;
  // Only rewrite the preview when the unsent message was the latest one.
  if (lastAt && lastAt === logAt) {
    await threadRef.set({ lastMessageBody: "Message unsent" }, { merge: true });
  }
}

const IG_MEDIA_PREFIX = (tenantId) => `tenants/${tenantId}/smsMedia/`;
const IG_MEDIA_MAX_PER_MESSAGE = 30;
const IG_MEDIA_MAX_BYTES = 40 * 1024 * 1024;
/** Before 2026-11-29 the server kept only 5 photos per message, so 5 may mean some were cut. */
const IG_OLD_MEDIA_LIMIT = 5;
// 2: also repairs newer messages whose copy failed when they arrived (2026-12-11).
const IG_MEDIA_REPAIR_VERSION = 2;
/** Tries per file each time we copy (a few seconds apart). */
const IG_MEDIA_TRIES = 3;
/** Copy jobs for new Instagram photos/videos (server only; apps never read this). */
const IG_MEDIA_JOBS = "igMediaJobs";
/** When a file still hasn't saved, try again (with fresh links from Instagram) after these waits. */
const IG_MEDIA_RETRY_DELAYS_MS = [5 * 60000, 30 * 60000, 2 * 3600000, 6 * 3600000];
const IG_SHARE_TYPES = { ig_reel: "reel", reel: "reel", ig_post: "post", share: "post", post: "post" };

function cleanHttps(raw) {
  const url = (raw || "").toString().trim();
  return url.startsWith("https://") ? url.slice(0, 2000) : "";
}

/**
 * For some shared reels and posts Instagram sends the post's page (instagram.com/reel/...) instead of
 * a file. That's a link to open or play in Instagram's player, never something to copy.
 * Returns the clean page link, or "" for anything else.
 */
function instagramPageLink(raw) {
  const m = /^https:\/\/(?:www\.)?instagram\.com\/(?:[A-Za-z0-9._]+\/)?(reels?|p|tv)\/([A-Za-z0-9_-]{8,60})(?:[/?#]|$)/i.exec(
    (raw || "").toString().trim()
  );
  if (!m) return "";
  const kind = m[1].toLowerCase() === "reels" ? "reel" : m[1].toLowerCase();
  return `https://www.instagram.com/${kind}/${m[2]}/`;
}

/** Reel / Post label for a page link. */
function shareKindFromPage(page) {
  return page.includes("/p/") ? "post" : "reel";
}

function igMediaExtension(contentType) {
  const ct = (contentType || "").toString().toLowerCase();
  if (ct.includes("png")) return "png";
  if (ct.includes("gif")) return "gif";
  if (ct.includes("webp")) return "webp";
  if (ct.includes("heic")) return "heic";
  if (ct.includes("mp4")) return "mp4";
  if (ct.includes("quicktime")) return "mov";
  if (ct.startsWith("audio/")) return ct.includes("mpeg") ? "mp3" : "m4a";
  if (ct.startsWith("video/")) return "mp4";
  return "jpg";
}

/** Guess from a saved file's name (our copies end in .mp4 / .m4a / .jpg ...). */
function mediaKindFromUrl(url) {
  const path = (url || "").toString().split("?")[0].toLowerCase();
  if (/\.(mp4|mov|m4v)$/.test(path) || /%2f[^/]*\.(mp4|mov|m4v)$/.test(path)) return "video";
  if (/\.(m4a|mp3|aac|wav)$/.test(path)) return "audio";
  return "image";
}

function isOurCopy(url) {
  return /^https:\/\/firebasestorage\.googleapis\.com\//i.test((url || "").toString());
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Downloads one Instagram file and keeps our own copy. Tries up to IG_MEDIA_TRIES times. */
async function saveOneInstagramMedia(bucket, tenantId, name, item) {
  const hint = item.hint || "image";
  let reason = "";
  for (let attempt = 0; attempt < IG_MEDIA_TRIES; attempt += 1) {
    // eslint-disable-next-line no-await-in-loop
    if (attempt) await sleep(attempt * 1500);
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 20000);
    try {
      // eslint-disable-next-line no-await-in-loop
      const res = await fetch(item.url, { redirect: "follow", signal: controller.signal });
      if (!res.ok) {
        reason = `http ${res.status}`;
        // An expired or refused link won't work on a second try; busy or broken servers might.
        if (res.status >= 400 && res.status < 500 && res.status !== 408 && res.status !== 429) break;
        continue;
      }
      const contentType = (res.headers.get("content-type") || "").split(";")[0].trim().toLowerCase();
      const main = contentType.split("/")[0];
      if (!["image", "video", "audio"].includes(main)) {
        reason = `type ${contentType || "none"}`;
        break;
      }
      // eslint-disable-next-line no-await-in-loop
      const buf = Buffer.from(await res.arrayBuffer());
      if (!buf.length) {
        reason = "empty";
        continue;
      }
      if (buf.length > IG_MEDIA_MAX_BYTES) {
        return { url: item.url, kind: main, failed: true, permanent: true, reason: "too large" };
      }
      const token = crypto.randomUUID();
      const path = `${name}.${igMediaExtension(contentType)}`;
      // eslint-disable-next-line no-await-in-loop
      await bucket.file(path).save(buf, {
        resumable: false,
        metadata: { contentType, metadata: { firebaseStorageDownloadTokens: token } },
      });
      return {
        url: `https://firebasestorage.googleapis.com/v0/b/${bucket.name}/o/${encodeURIComponent(path)}?alt=media&token=${token}`,
        kind: main,
      };
    } catch (e) {
      reason = e && e.name === "AbortError" ? "timeout" : (e && e.message) || "error";
    } finally {
      clearTimeout(timer);
    }
  }
  return { url: item.url, kind: hint, failed: true, reason };
}

/**
 * Instagram's photo/video links expire, so keep our own copy (same private folder as texted photos).
 * items: [{ url, hint: "image"|"video"|"audio"|"file", keep? }]. Returns [{ url, kind, failed?, reason? }] in order.
 * A file that can't be copied keeps Instagram's link and is marked failed.
 */
async function persistInstagramMedia(tenantId, logId, items) {
  if (!items.length) return [];
  const bucket = admin.storage().bucket();
  const stamp = Date.now();
  const tag = ((logId || "").slice(-24) || stamp.toString(36)).replace(/[^A-Za-z0-9_-]/g, "_");
  return Promise.all(
    items.map(async (item, i) => {
      if (item.keep) return { url: item.url, kind: item.hint || "image" };
      try {
        return await saveOneInstagramMedia(bucket, tenantId, `${IG_MEDIA_PREFIX(tenantId)}ig_${stamp}_${tag}_${i}`, item);
      } catch (e) {
        console.warn("instagram media save", e && e.message ? e.message : e);
        return { url: item.url, kind: item.hint || "image", failed: true, reason: "error" };
      }
    })
  );
}

/** Removes our saved copies (used when the client unsends). */
async function deleteInstagramMediaCopies(tenantId, urls) {
  const prefix = IG_MEDIA_PREFIX(tenantId);
  const bucket = admin.storage().bucket();
  await Promise.all(
    (Array.isArray(urls) ? urls : []).map(async (url) => {
      const match = /\/o\/([^?]+)/.exec((url || "").toString());
      const path = match ? decodeURIComponent(match[1]) : "";
      if (!path.startsWith(prefix)) return;
      try {
        await bucket.file(path).delete();
      } catch (_) {
        // Already gone.
      }
    })
  );
}

/**
 * What a webhook message carries: the files to show, plus a Reel / Post / Story label.
 * Shared reels and posts, story mentions and story replies all come with a media link.
 */
function mediaFromWebhookMessage(message) {
  const attachments = Array.isArray(message.attachments) ? message.attachments : [];
  const items = [];
  let share = null;
  for (const item of attachments) {
    const type = ((item && item.type) || "").toString().toLowerCase();
    const payload = (item && item.payload) || {};
    const url = cleanHttps(payload.url || payload.story_media_url);
    const page = instagramPageLink(url);
    if (IG_SHARE_TYPES[type] || page) {
      if (!share) {
        share = {
          kind: page ? shareKindFromPage(page) : IG_SHARE_TYPES[type],
          context: "shared",
          title: (payload.title || "").toString().trim().slice(0, 200),
          mediaId: (payload.reel_video_id || payload.ig_post_media_id || "").toString().trim().slice(0, 64),
        };
      }
      if (page) {
        // Only the post's page, no file: the apps play it in Instagram's player.
        if (!share.url) share.url = page;
      } else if (url) {
        items.push({ url, hint: IG_SHARE_TYPES[type] === "reel" ? "video" : "image" });
      }
      continue;
    }
    if (type === "story_mention") {
      if (!share) share = { kind: "story", context: "mention" };
      if (url) items.push({ url, hint: "image" });
      continue;
    }
    if (url) {
      const hint = ["video", "audio", "file"].includes(type) ? type : "image";
      items.push({ url, hint });
    }
  }
  const story = message.reply_to && message.reply_to.story;
  if (story) {
    if (!share) share = { kind: "story", context: "reply" };
    const url = cleanHttps(story.url);
    if (url) items.push({ url, hint: "image" });
  }
  return { items: items.slice(0, IG_MEDIA_MAX_PER_MESSAGE), share };
}

/** Conversation list text for a message with no words. */
function mediaPreview(share, kinds) {
  if (share) {
    if (share.kind === "story") return share.context === "mention" ? "Mentioned you in their story" : "Replied to your story";
    return share.kind === "reel" ? "Shared a reel" : "Shared a post";
  }
  const list = (kinds || []).filter((k) => k !== "missing");
  if (!list.length) return "Attachment";
  if (list.every((k) => k === "audio")) return "Voice message";
  if (list.length === 1) return list[0] === "video" ? "Video" : "Photo";
  if (list.every((k) => k === "image")) return `${list.length} photos`;
  if (list.every((k) => k === "video")) return `${list.length} videos`;
  return `${list.length} photos and videos`;
}

/**
 * Asks Instagram for a message again to get fresh file links (and every photo, not just 5).
 * Instagram only answers for recent messages (about the last 20 in a conversation).
 */
async function refetchInstagramMessageMedia(token, mid) {
  for (const fields of ["id,attachments,shares,story", "id,attachments"]) {
    try {
      const url = new URL(`${GRAPH}/v21.0/${encodeURIComponent(mid)}`);
      url.searchParams.set("fields", fields);
      url.searchParams.set("access_token", token);
      // eslint-disable-next-line no-await-in-loop
      const res = await fetch(url);
      // eslint-disable-next-line no-await-in-loop
      const json = await readJson(res);
      if (!res.ok || !json) continue;
      const items = [];
      let share = null;
      const attachments = (json.attachments && Array.isArray(json.attachments.data) && json.attachments.data) || [];
      for (const a of attachments) {
        const video = a.video_data && cleanHttps(a.video_data.url);
        const image = a.image_data && cleanHttps(a.image_data.url);
        const file = cleanHttps(a.file_url);
        const mime = (a.mime_type || "").toString().toLowerCase();
        const page = instagramPageLink(video || image || file);
        if (page) {
          if (!share) share = { kind: shareKindFromPage(page), context: "shared", title: "" };
          if (!share.url) share.url = page;
          continue;
        }
        if (video) items.push({ url: video, hint: "video" });
        else if (image) items.push({ url: image, hint: "image" });
        else if (file) items.push({ url: file, hint: mime.startsWith("video") ? "video" : mime.startsWith("audio") ? "audio" : "image" });
      }
      const shares = (json.shares && Array.isArray(json.shares.data) && json.shares.data) || [];
      for (const s of shares) {
        const link = cleanHttps(s.link);
        if (!share) share = { kind: "post", context: "shared", title: (s.name || "").toString().trim().slice(0, 200) };
        if (link && !/^https:\/\/(www\.)?instagram\.com\//i.test(link)) items.push({ url: link, hint: "image" });
        else if (link) share.url = link;
      }
      const story = json.story && (json.story.reply_to || json.story.mention);
      if (story) {
        share = { kind: "story", context: json.story.mention ? "mention" : "reply" };
        const link = cleanHttps(story.link);
        if (link) items.push({ url: link, hint: "image" });
      }
      return { items: items.slice(0, IG_MEDIA_MAX_PER_MESSAGE), share };
    } catch (e) {
      console.warn("instagram refetch", e && e.message ? e.message : e);
    }
  }
  return null;
}

/** Saves our own copy of an older message's photos/videos (and recovers cut-off photos when Instagram allows). */
async function repairLogMedia(tenantId, logId, log, token) {
  const savedUrls = (Array.isArray(log.mediaUrls) ? log.mediaUrls : []).map((u) => (u || "").toString());
  const savedKinds = Array.isArray(log.mediaKinds) ? log.mediaKinds.map((k) => (k || "").toString()) : [];
  // A reel's page saved in a file's place (older messages): keep it as the link, not as a file.
  const page = savedUrls.map(instagramPageLink).find(Boolean) || "";
  const keep = savedUrls.map((u, i) => i).filter((i) => savedUrls[i] && !instagramPageLink(savedUrls[i]));
  const urls = keep.map((i) => savedUrls[i]);
  const savedKind = keep.map((i) => savedKinds[i] || "");
  if (page && !urls.length) {
    return {
      mediaUrls: [],
      mediaKinds: [],
      igShare: { ...(log.igShare || { kind: shareKindFromPage(page), context: "shared" }), url: page },
      igMediaRepairedAt: admin.firestore.FieldValue.serverTimestamp(),
    };
  }
  const mid = (log.igMid || logId || "").toString();
  let share = null;
  let triedGraph = false;
  const fromGraph = async () => {
    triedGraph = true;
    if (!token || !mid) return null;
    const fresh = await refetchInstagramMessageMedia(token, mid);
    if (!fresh || !fresh.items.length) {
      if (fresh && fresh.share) share = fresh.share;
      return null;
    }
    share = fresh.share;
    return persistInstagramMedia(tenantId, logId, fresh.items);
  };

  let result = null;
  if (urls.length === IG_OLD_MEDIA_LIMIT) result = await fromGraph();
  if (!result) {
    result = await persistInstagramMedia(
      tenantId,
      logId,
      urls.map((url, i) => {
        const known = savedKind[i];
        const hint = known && known !== "missing" ? known : mediaKindFromUrl(url);
        return { url, hint, keep: isOurCopy(url) };
      })
    );
    if (result.some((r) => r.failed) && !triedGraph) {
      const again = await fromGraph();
      const ok = (list) => list.filter((r) => !r.failed).length;
      if (again && ok(again) >= ok(result)) result = again;
    }
  }
  const patch = {
    mediaUrls: result.map((r) => r.url),
    mediaKinds: result.map((r) => (r.failed ? "missing" : r.kind)),
    igMediaRepairedAt: admin.firestore.FieldValue.serverTimestamp(),
  };
  const link = page || (share && share.url) || "";
  if (share && !log.igShare) patch.igShare = link ? { ...share, url: link } : share;
  else if (link && log.igShare && !log.igShare.url) patch.igShare = { ...log.igShare, url: link };
  return patch;
}

/**
 * The Instagram page of a shared reel/post, from its media id. Instagram usually answers only for
 * the shop's own posts; for anyone else's it refuses and "View on Instagram" opens the chat instead.
 */
async function fetchSharePermalink(token, mediaId) {
  const id = (mediaId || "").toString().trim();
  if (!token || !/^\d{5,40}$/.test(id)) return "";
  try {
    const url = new URL(`${GRAPH}/v21.0/${id}`);
    url.searchParams.set("fields", "permalink");
    url.searchParams.set("access_token", token);
    const res = await fetch(url);
    const json = await readJson(res);
    const link = res.ok && json ? cleanHttps(json.permalink) : "";
    return /^https:\/\/(www\.)?instagram\.com\//i.test(link) ? link : "";
  } catch (_) {
    return "";
  }
}

function igMediaJobRef(tenantId, logId) {
  return getDb().collection(IG_MEDIA_JOBS).doc(`${tenantId}__${logId}`.slice(0, 1400));
}

/** A new message's photos/videos: copy them in the background so Instagram gets its "ok" right away. */
async function queueInstagramMediaCopy(tenantId, logId, igUserId, mid) {
  await igMediaJobRef(tenantId, logId).set({
    tenantId,
    logId,
    igUserId: (igUserId || "").toString(),
    mid: (mid || "").toString().slice(0, 1000),
    tries: 0,
    claims: 0,
    // Backup: if the first copy never runs, the 15-minute job picks this up.
    nextAttemptAt: admin.firestore.Timestamp.fromMillis(Date.now() + 10 * 60000),
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
}

/**
 * Copies a message's photos/videos that aren't saved yet. The message itself holds the progress:
 * a file is done once its link is our copy. Asks Instagram for the message again to count its files
 * (recovers any the webhook left out) and, on later tries, for fresh links. Writes one log line per try.
 */
async function runInstagramMediaJob(jobRef, job) {
  const tenantId = (job.tenantId || "").toString();
  const logId = (job.logId || "").toString();
  if (!tenantId || !logId) {
    await jobRef.delete();
    return;
  }
  const logRef = tenantCol(tenantId, "smsLog").doc(logId);
  const snap = await logRef.get();
  const log = snap.exists ? snap.data() || {} : null;
  if (!log || log.igUnsent === true) {
    await jobRef.delete();
    return;
  }
  const tries = (Number(job.tries) || 0) + 1;
  const final = tries > IG_MEDIA_RETRY_DELAYS_MS.length;
  let urls = (Array.isArray(log.mediaUrls) ? log.mediaUrls : []).map((u) => (u || "").toString());
  let kinds = (Array.isArray(log.mediaKinds) ? log.mediaKinds : []).map((k) => (k || "").toString());
  const webhookCount = urls.length;

  let instagramCount = "?";
  let recovered = 0;
  let shareLink = "";
  const located = job.igUserId ? await findInstagramAccount(job.igUserId) : null;
  const token = ((located && located.account && located.account.igToken) || "").toString().trim();
  const mid = (job.mid || log.igMid || "").toString();
  if (token && mid) {
    const fresh = await refetchInstagramMessageMedia(token, mid);
    if (fresh) {
      instagramCount = String(fresh.items.length);
      // A shared reel/post: keep its Instagram link so "View on Instagram" opens it.
      if (log.igShare && !log.igShare.url && fresh.share && fresh.share.url) shareLink = fresh.share.url;
      const sameShape = fresh.items.length === urls.length;
      if (!log.igShare && !fresh.share && fresh.items.length > urls.length) {
        // The webhook left some out: keep what's saved, take Instagram's list for the rest.
        recovered = fresh.items.length - urls.length;
        const nextUrls = [];
        const nextKinds = [];
        fresh.items.forEach((item, i) => {
          const done = i < urls.length && isOurCopy(urls[i]);
          nextUrls.push(done ? urls[i] : item.url);
          nextKinds.push(done ? kinds[i] || item.hint : item.hint);
        });
        urls = nextUrls;
        kinds = nextKinds;
      } else if (sameShape && tries > 1) {
        // Earlier links may have expired by now.
        urls = urls.map((u, i) => (isOurCopy(u) || kinds[i] === "missing" ? u : fresh.items[i].url));
      }
    }
  }

  if (token && !shareLink && log.igShare && !log.igShare.url && log.igShare.mediaId && tries === 1) {
    shareLink = await fetchSharePermalink(token, log.igShare.mediaId);
  }

  const todo = [];
  urls.forEach((u, i) => {
    if (u && !isOurCopy(u) && kinds[i] !== "missing") todo.push(i);
  });
  const results = await persistInstagramMedia(
    tenantId,
    logId,
    todo.map((i) => ({ url: urls[i], hint: kinds[i] || "image" }))
  );
  const failed = [];
  const reasons = [];
  results.forEach((r, n) => {
    const i = todo[n];
    urls[i] = r.url;
    if (r.failed) {
      failed.push(i);
      if (r.reason) reasons.push(r.reason);
      kinds[i] = final || r.permanent ? "missing" : r.kind;
    } else {
      kinds[i] = r.kind;
    }
  });
  const stillFailing = failed.filter((i) => kinds[i] !== "missing");

  // The client may have unsent while we were copying.
  const latest = await logRef.get();
  if (!latest.exists || (latest.data() || {}).igUnsent === true) {
    await deleteInstagramMediaCopies(tenantId, urls);
    await jobRef.delete();
    return;
  }
  const del = admin.firestore.FieldValue.delete();
  await logRef.set(
    {
      mediaUrls: urls,
      mediaKinds: kinds,
      igMediaPending: del,
      igMediaFailed: stillFailing.length ? stillFailing.length : del,
      ...(shareLink ? { igShare: { ...log.igShare, url: shareLink } } : {}),
    },
    { merge: true }
  );

  const saved = urls.filter((u) => isOurCopy(u)).length;
  const line =
    `[IG media] tenant=${tenantId} log=${logId.slice(-16)} try=${tries} webhook=${webhookCount} ` +
    `instagram=${instagramCount} recovered=${recovered} saved=${saved}/${urls.length} failed=${failed.length} ` +
    `kinds=${kinds.join(",")}${reasons.length ? ` reasons=${[...new Set(reasons)].join("|")}` : ""}`;
  if (failed.length && failed.length === stillFailing.length) console.warn(line);
  else if (failed.length) console.error(`[ALERT] Instagram photos not saved. ${line}`);
  else console.log(line);

  if (stillFailing.length && !final) {
    await jobRef.set(
      {
        tries,
        nextAttemptAt: admin.firestore.Timestamp.fromMillis(Date.now() + IG_MEDIA_RETRY_DELAYS_MS[tries - 1]),
      },
      { merge: true }
    );
  } else {
    await jobRef.delete();
  }
}

/** Marks a job as being worked on (so the 15-minute job doesn't start it again), then runs it. */
async function claimAndRunInstagramMediaJob(ref, job) {
  const claims = (Number(job.claims) || 0) + 1;
  if (claims > IG_MEDIA_RETRY_DELAYS_MS.length + 4) {
    console.error(`[ALERT] Instagram photo copy keeps crashing; gave up. tenant=${job.tenantId} log=${job.logId}`);
    await ref.delete();
    return;
  }
  await ref.set(
    { claims, nextAttemptAt: admin.firestore.Timestamp.fromMillis(Date.now() + 20 * 60000) },
    { merge: true }
  );
  try {
    await runInstagramMediaJob(ref, { ...job, claims });
  } catch (e) {
    console.error(`[IG media] copy failed tenant=${job.tenantId} log=${job.logId}`, e);
  }
}

async function handleMessagingEvent(located, igUserId, token, event) {
  if (event && event.read) {
    await handleSeenEvent(located, igUserId, event);
    return;
  }
  const message = event && event.message;
  if (!message) return;
  if (message.is_deleted === true) {
    await handleUnsend(located, igUserId, event, message);
    return;
  }
  const isEcho = message.is_echo === true;
  const senderId = ((event.sender && event.sender.id) || "").toString().trim();
  const recipientId = ((event.recipient && event.recipient.id) || "").toString().trim();
  const customerId = isEcho ? recipientId : senderId;
  if (!customerId || customerId === igUserId) return;

  const text = (message.text || "").toString();
  const { items: mediaItems, share } = mediaFromWebhookMessage(message);
  if (!text.trim() && !mediaItems.length && !share) return;

  const at = eventMs(event.timestamp);
  const threadId = threadIdFor(igUserId, customerId);
  let clientName = "";
  let igUsername = "";
  if (!isEcho && token) {
    const profile = await fetchScopedProfile(customerId, token);
    if (profile) {
      igUsername = profile.username || "";
      clientName = displayHandle(profile.username);
    }
  }
  if (!clientName) clientName = displayHandle(igUsername) || "Instagram";

  const preview = text.trim()
    ? text.trim().slice(0, 500)
    : mediaPreview(share, mediaItems.map((m) => m.hint));
  const direction = isEcho ? "outbound" : "inbound";
  const logPayload = {
    channel: "instagram",
    direction,
    from: isEcho ? igUserId : customerId,
    to: isEcho ? customerId : igUserId,
    threadId,
    body: text.slice(0, 1000),
    clientName: clientName.slice(0, 120),
    igScopedUserId: customerId,
    assignedMemberUid: located.assignedMemberUid || "",
    smsLineScope: located.smsLineScope,
    createdAt: admin.firestore.Timestamp.fromMillis(at),
  };
  if (share) logPayload.igShare = share;
  if (igUsername) logPayload.igUsername = igUsername;
  if (message.mid) logPayload.igMid = message.mid.toString().slice(0, 1000);

  const logId = logDocId(message.mid);
  const logRef = logId
    ? getDb()
        .collection("tenants")
        .doc(located.tenantId)
        .collection("smsLog")
        .doc(logId)
    : getDb().collection("tenants").doc(located.tenantId).collection("smsLog").doc();

  let created = false;
  const existing = logId ? await logRef.get() : null;
  if (!existing || !existing.exists) {
    // Save the message now with Instagram's links; a background job copies the files (with retries),
    // so Instagram gets its "ok" quickly. Only for new messages (Meta can deliver the same event twice).
    if (mediaItems.length) {
      logPayload.mediaUrls = mediaItems.map((m) => m.url);
      logPayload.mediaKinds = mediaItems.map((m) => m.hint);
      logPayload.igMediaPending = true;
    }
    await logRef.set(logPayload);
    created = true;
    if (mediaItems.length) {
      try {
        await queueInstagramMediaCopy(located.tenantId, logRef.id, igUserId, message.mid);
      } catch (e) {
        console.error(`[ALERT] Instagram photos not queued for saving. tenant=${located.tenantId} log=${logRef.id}`, e);
      }
    }
  }

  const threadPatch = {
    threadId,
    channel: "instagram",
    igScopedUserId: customerId,
    lastDirection: direction,
    lastMessageBody: preview.slice(0, 500),
    lastMessageAt: admin.firestore.Timestamp.fromMillis(at),
    // A reply from the Instagram app counts as reading the conversation.
    [isEcho ? "lastOutboundAt" : "lastInboundAt"]: admin.firestore.Timestamp.fromMillis(at),
    assignedMemberUid: located.assignedMemberUid || "",
    smsLineScope: located.smsLineScope,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    hiddenAt: admin.firestore.FieldValue.delete(),
  };
  if (!isEcho) {
    threadPatch.igWindowExpiresAt = admin.firestore.Timestamp.fromMillis(at + WINDOW_MS);
    if (igUsername || (clientName && clientName !== "Instagram")) {
      threadPatch.clientName = clientName.slice(0, 120);
    }
    if (igUsername) threadPatch.igUsername = igUsername;
  }
  await getDb()
    .collection("tenants")
    .doc(located.tenantId)
    .collection("smsThreads")
    .doc(threadId)
    .set(threadPatch, { merge: true });

  if (!created || isEcho) return;
  await Promise.race([
    sms
      .notifyInboundClientSms(located.tenantId, {
        threadId,
        counterpartPhone: "",
        bodyPreview: preview,
        clientName,
        assignedMemberUid: located.assignedMemberUid,
        smsLineScope: located.smsLineScope,
        pushType: "instagram_message",
        fallbackName: clientName,
      })
      .catch((e) => {
        console.warn("instagram notify", e.message || e);
      }),
    new Promise((resolve) => setTimeout(resolve, 5000)),
  ]);
}

const instagramOAuthCallback = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets })
  .https.onRequest(async (req, res) => {
    const params = req.method === "POST" ? req.body || {} : req.query || {};
    const error = (params.error_description || params.error || "").toString().trim();
    if (error) {
      res.status(400).type("html").send(htmlPage("Instagram was not connected", error));
      return;
    }
    const code = (params.code || "").toString().trim();
    const stateToken = (params.state || "").toString().trim();
    const secret = instagramSecret();
    const state = readState(stateToken, secret);
    if (!code || !state || (state.scope !== "tenant" && state.scope !== "member")) {
      res
        .status(400)
        .type("html")
        .send(
          htmlPage(
            "Connect link expired",
            "Go back to Get Bookking and tap Connect again."
          )
        );
      return;
    }

    try {
      const caller = await loadCaller(state.uid);
      if (caller.tenantId !== state.tenantId) {
        throw new Error("This connect link does not match the signed-in business.");
      }
      assertScope(caller, state.scope);
      assertPaid(caller, state.scope === "member");
      const shortToken = await exchangeCode(code);
      const longLived = await exchangeLongLived(shortToken);
      const profile = await fetchMe(longLived.token);
      await claimIgAccount(profile.igUserId, {
        tenantId: caller.tenantId,
        uid: caller.uid,
        scope: state.scope,
        username: profile.username,
      });
      let provisionError = "";
      try {
        await subscribeMessages(longLived.token);
      } catch (e) {
        provisionError = (e.message || "Instagram did not turn on message delivery.").toString();
      }
      const patch = {
        igStatus: "connected",
        igUserId: profile.igUserId,
        igUsername: profile.username,
        igToken: longLived.token,
        igTokenExpiresAt: admin.firestore.Timestamp.fromMillis(
          Date.now() + longLived.expiresIn * 1000
        ),
        igConnectedAt: admin.firestore.FieldValue.serverTimestamp(),
        igConnectedByUid: caller.uid,
        igProvisionError: provisionError,
      };
      if (!provisionError) patch.igSubscribedFields = SUBSCRIBED_FIELDS;
      await accountRef(caller, state.scope).set(patch, { merge: true });
      const note = provisionError
        ? `Connected @${profile.username}. ${provisionError} You can close this and return to Get Bookking.`
        : `Connected @${profile.username || "Instagram"}. You can close this and return to Get Bookking.`;
      res.status(200).type("html").send(htmlPage("Instagram connected", note));
    } catch (e) {
      console.error("instagramOAuthCallback", e);
      const message =
        (e && e.message) || "Instagram could not be connected. Go back and try again.";
      if (state && state.uid) {
        try {
          const caller = await loadCaller(state.uid);
          await accountRef(caller, state.scope).set(
            {
              igStatus: "failed",
              igProvisionError: message.toString().slice(0, 300),
            },
            { merge: true }
          );
        } catch (_) {
          /* status is best-effort */
        }
      }
      res.status(400).type("html").send(htmlPage("Instagram was not connected", message));
    }
  });

const startInstagramConnect = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets })
  .https.onCall(async (data, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Must be signed in.");
    }
    const scope = ((data && data.scope) || "tenant").toString().trim();
    const caller = await loadCaller(context.auth.uid);
    assertScope(caller, scope);
    assertPaid(caller, scope === "member");
    const secret = instagramSecret();
    if (!secret) {
      throw new functions.https.HttpsError(
        "failed-precondition",
        "Instagram is not configured yet."
      );
    }
    await accountRef(caller, scope).set({ igStatus: "connecting" }, { merge: true });
    const state = signState(
      {
        tenantId: caller.tenantId,
        uid: caller.uid,
        scope,
        exp: Date.now() + STATE_TTL_MS,
      },
      secret
    );
    const url = new URL("https://www.instagram.com/oauth/authorize");
    url.searchParams.set("client_id", IG_APP_ID);
    url.searchParams.set("redirect_uri", redirectUri());
    url.searchParams.set("response_type", "code");
    url.searchParams.set("scope", IG_SCOPES);
    url.searchParams.set("state", state);
    return { authorizeUrl: url.toString() };
  });

const disconnectInstagram = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets })
  .https.onCall(async (data, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Must be signed in.");
    }
    const scope = ((data && data.scope) || "tenant").toString().trim();
    const caller = await loadCaller(context.auth.uid);
    assertScope(caller, scope);
    const ref = accountRef(caller, scope);
    const snap = await ref.get();
    const current = snap.exists ? snap.data() || {} : {};
    const igUserId = (current.igUserId || "").toString().trim();
    const token = (current.igToken || "").toString().trim();
    await unsubscribeMessages(token);
    await releaseIgAccount(igUserId, {
      tenantId: caller.tenantId,
      uid: caller.uid,
      scope,
    });
    await ref.set(clearedIgFields(), { merge: true });
    return { ok: true };
  });

/**
 * Loads an Instagram conversation the caller may act on, plus the business account and token.
 * needsWindow: Instagram only allows sends within 24 hours of the client's last message.
 */
async function loadThreadForCaller(caller, threadId, { needsWindow = false, needsToken = true } = {}) {
  if (!threadId.startsWith("ig:")) {
    throw new functions.https.HttpsError("invalid-argument", "An Instagram conversation is required.");
  }
  const threadRef = tenantCol(caller.tenantId, "smsThreads").doc(threadId);
  const threadSnap = await threadRef.get();
  if (!threadSnap.exists) {
    throw new functions.https.HttpsError("not-found", "Conversation not found.");
  }
  const thread = threadSnap.data() || {};
  if ((thread.channel || "").toString() !== "instagram") {
    throw new functions.https.HttpsError("failed-precondition", "This is not an Instagram conversation.");
  }
  const scope = (thread.smsLineScope || "tenant").toString();
  const assigned = (thread.assignedMemberUid || "").toString().trim();
  if (scope === "member") {
    if (assigned !== caller.uid) {
      throw new functions.https.HttpsError(
        "permission-denied",
        "You can only reply in your own Instagram conversations."
      );
    }
  } else if (!(caller.isOwner || caller.accessRole === "manager")) {
    throw new functions.https.HttpsError(
      "permission-denied",
      "You do not have permission to reply to the business Instagram."
    );
  }
  if (needsWindow) {
    const exp = thread.igWindowExpiresAt;
    const expMs = exp && typeof exp.toMillis === "function" ? exp.toMillis() : 0;
    if (!expMs || expMs < Date.now()) {
      throw new functions.https.HttpsError("failed-precondition", WINDOW_CLOSED_MESSAGE);
    }
  }
  const customerId = (thread.igScopedUserId || "").toString().trim();
  const parts = threadId.split(":");
  const businessIgId = parts.length >= 3 ? parts[1] : "";
  if (!customerId || !businessIgId) {
    throw new functions.https.HttpsError("failed-precondition", "This Instagram conversation is incomplete.");
  }
  const out = { threadRef, thread, scope, assigned, customerId, businessIgId, token: "" };
  if (!needsToken) return out;
  out.token = await tokenForThread(caller, out);
  return out;
}

/** The connected account's Instagram token for a conversation (throws if not connected). */
async function tokenForThread(caller, { scope, businessIgId }) {
  const accountDoc =
    scope === "member"
      ? getDb().collection("users").doc(caller.uid)
      : getDb().collection("tenants").doc(caller.tenantId);
  const accountSnap = await accountDoc.get();
  let account = accountSnap.exists ? accountSnap.data() || {} : {};
  account = await maybeRefreshAccount(accountDoc, account);
  if ((account.igStatus || "") !== "connected" || (account.igUserId || "") !== businessIgId) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      "Instagram is not connected for this conversation."
    );
  }
  const token = (account.igToken || "").toString().trim();
  if (!token) {
    throw new functions.https.HttpsError("failed-precondition", "Instagram login expired. Connect again.");
  }
  return token;
}

async function graphSend(ctx, message) {
  const url = new URL(`${GRAPH}/v21.0/${encodeURIComponent(ctx.businessIgId)}/messages`);
  const res = await fetch(url, {
    method: "POST",
    headers: { Authorization: `Bearer ${ctx.token}`, "Content-Type": "application/json" },
    body: JSON.stringify({ recipient: { id: ctx.customerId }, ...message }),
  });
  const json = await readJson(res);
  if (!res.ok) {
    const raw = graphErrorMessage(json, "Instagram could not send that message.");
    const lowered = raw.toLowerCase();
    const msg = lowered.includes("24") || lowered.includes("window") ? WINDOW_CLOSED_MESSAGE : raw;
    throw new functions.https.HttpsError("failed-precondition", msg);
  }
  return json;
}

const sendClientInstagramMessage = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets })
  .https.onCall(async (data, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Must be signed in.");
    }
    const caller = await loadCaller(context.auth.uid);
    assertPaid(caller, !caller.isOwner);
    const threadId = ((data && data.threadId) || "").toString().trim();
    const body = ((data && data.body) || "").toString().trim();
    // Forward: a photo or video already saved in this shop's message storage.
    const mediaUrl = ((data && data.mediaUrl) || "").toString().trim();
    const mediaKindRaw = ((data && data.mediaKind) || "image").toString().trim().toLowerCase();
    const mediaKind = ["image", "video", "audio"].includes(mediaKindRaw) ? mediaKindRaw : "image";
    if (mediaUrl) {
      const ownPrefix = encodeURIComponent(IG_MEDIA_PREFIX(caller.tenantId));
      if (!isOurCopy(mediaUrl) || !mediaUrl.includes(`/o/${ownPrefix}`) || mediaUrl.length > 2000) {
        throw new functions.https.HttpsError("invalid-argument", "That photo or video can't be forwarded.");
      }
    }
    if (!threadId.startsWith("ig:") || (!body && !mediaUrl)) {
      throw new functions.https.HttpsError(
        "invalid-argument",
        "A message and an Instagram conversation are required."
      );
    }
    if (body.length > 1000) {
      throw new functions.https.HttpsError(
        "invalid-argument",
        "Instagram messages are limited to 1000 characters."
      );
    }
    // A payment or deposit link: keep what it is, so the app can draw it as a card.
    const payment = {};
    const paymentKind = ((data && data.paymentKind) || "").toString();
    const paymentUrl = ((data && data.paymentUrl) || "").toString().trim();
    const amountCents = Math.round(Number(data && data.amountCents));
    if (["deposit", "payment"].includes(paymentKind) && /^https:\/\//.test(paymentUrl) &&
        body.includes(paymentUrl) && amountCents > 0) {
      Object.assign(payment, { paymentKind, paymentUrl, amountCents });
    }
    const ctx = await loadThreadForCaller(caller, threadId, { needsWindow: true });

    const json = await graphSend(
      ctx,
      mediaUrl
        ? { message: { attachment: { type: mediaKind, payload: { url: mediaUrl } } } }
        : { message: { text: body } }
    );

    const thread = ctx.thread;
    const clientName = (
      displayHandle(thread.igUsername) ||
      (data && data.clientName) ||
      thread.clientName ||
      "Instagram"
    )
      .toString()
      .slice(0, 120);
    const now = admin.firestore.FieldValue.serverTimestamp();
    const messageId = (json.message_id || "").toString().trim();
    const logId = logDocId(messageId);
    const logCollection = tenantCol(caller.tenantId, "smsLog");
    const logRef = logId ? logCollection.doc(logId) : logCollection.doc();
    const preview = mediaUrl ? (mediaKind === "video" ? "Video" : mediaKind === "audio" ? "Voice message" : "Photo") : body.slice(0, 500);
    // The echo webhook uses this same message id; skip if it already logged this message.
    const existingLog = logId ? await logRef.get() : null;
    if (!existingLog || !existingLog.exists) {
      const log = {
        channel: "instagram",
        direction: "outbound",
        from: ctx.businessIgId,
        to: ctx.customerId,
        threadId,
        body: mediaUrl ? "" : body.slice(0, 1000),
        clientName,
        igScopedUserId: ctx.customerId,
        assignedMemberUid: ctx.assigned,
        smsLineScope: ctx.scope,
        createdAt: now,
      };
      if (mediaUrl) {
        log.mediaUrls = [mediaUrl];
        log.mediaKinds = [mediaKind];
      }
      Object.assign(log, payment);
      await logRef.set(log);
    } else if (payment.paymentKind) {
      // The echo webhook logged it first, without the payment details.
      await logRef.set(payment, { merge: true });
    }
    await ctx.threadRef.set(
      {
        lastDirection: "outbound",
        lastMessageBody: preview,
        lastMessageAt: now,
        lastOutboundAt: now,
        clientName,
        updatedAt: now,
      },
      { merge: true }
    );
    return { ok: true, threadId };
  });

/**
 * Older Instagram photos and videos were saved as Instagram links (they expire) and only 5 photos
 * per message were kept. When a conversation opens, save our own copies, ask Instagram again for
 * cut-off or expired files, and record which files are videos. Runs once per conversation; never
 * throws to the app. Params: { threadId }
 */
const repairInstagramThreadMedia = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets, timeoutSeconds: 300, memory: "512MB" })
  .https.onCall(async (data, context) => {
    if (!context.auth) return { ok: false };
    try {
      const caller = await loadCaller(context.auth.uid);
      const threadId = ((data && data.threadId) || "").toString().trim();
      const ctx = await loadThreadForCaller(caller, threadId, { needsToken: false });
      if (ctx.thread.igMediaRepairV === IG_MEDIA_REPAIR_VERSION) return { ok: true, skipped: true };
      let token = "";
      try {
        token = await tokenForThread(caller, ctx);
      } catch (_) {
        // Not connected any more: still copy links that work.
      }
      const logs = await tenantCol(caller.tenantId, "smsLog").where("threadId", "==", threadId).get();
      const started = Date.now();
      let fixed = 0;
      let pending = 0;
      for (const doc of logs.docs) {
        const log = doc.data() || {};
        if ((log.channel || "") !== "instagram" || log.igUnsent === true || log.igMediaPending === true) continue;
        // The background job is still retrying this one; leave it to finish.
        if (log.igMediaFailed) continue;
        if (!Array.isArray(log.mediaUrls) || !log.mediaUrls.length) continue;
        if (Array.isArray(log.mediaKinds)) {
          // Already sorted out unless a file is still Instagram's link (its copy failed when it arrived),
          // or a reel's page is sitting where a file should be.
          const kinds = log.mediaKinds;
          const unsaved = log.mediaUrls.some((u, i) => instagramPageLink(u) || (!isOurCopy(u) && kinds[i] !== "missing"));
          if (!unsaved) continue;
        }
        if (Date.now() - started > 240000) {
          pending += 1;
          continue;
        }
        // eslint-disable-next-line no-await-in-loop
        const patch = await repairLogMedia(caller.tenantId, doc.id, log, token);
        // eslint-disable-next-line no-await-in-loop
        await doc.ref.set(patch, { merge: true });
        fixed += 1;
      }
      if (!pending) await ctx.threadRef.set({ igMediaRepairV: IG_MEDIA_REPAIR_VERSION }, { merge: true });
      return { ok: true, fixed, pending };
    } catch (e) {
      console.warn("repairInstagramThreadMedia", (e && e.message) || e);
      return { ok: false };
    }
  });

/**
 * Lets the client see "Seen" when the shop opens their messages (sender_action mark_seen).
 * Best effort: never throws to the app. Params: { threadId }
 */
const markInstagramThreadSeen = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets })
  .https.onCall(async (data, context) => {
    if (!context.auth) return { ok: false };
    try {
      const caller = await loadCaller(context.auth.uid);
      const threadId = ((data && data.threadId) || "").toString().trim();
      const ctx = await loadThreadForCaller(caller, threadId, { needsWindow: true });
      if ((ctx.thread.lastDirection || "") !== "inbound") return { ok: true, skipped: true };
      await graphSend(ctx, { sender_action: "mark_seen" });
      return { ok: true };
    } catch (e) {
      console.warn("markInstagramThreadSeen", (e && e.message) || e);
      return { ok: false };
    }
  });

/**
 * "Delete from Get Bookking": hides a message or a whole conversation in the inbox only.
 * Instagram itself does not allow a business to delete DMs. Params: { threadId, messageId? }
 */
const hideInstagramInboxItem = functions
  .region(REGION)
  .https.onCall(async (data, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Must be signed in.");
    }
    const caller = await loadCaller(context.auth.uid);
    const threadId = ((data && data.threadId) || "").toString().trim();
    const messageId = ((data && data.messageId) || "").toString().trim();
    const ctx = await loadThreadForCaller(caller, threadId, { needsToken: false });
    const stamp = { hiddenAt: admin.firestore.FieldValue.serverTimestamp(), hiddenByUid: caller.uid };
    if (messageId) {
      const logRef = tenantCol(caller.tenantId, "smsLog").doc(messageId);
      const snap = await logRef.get();
      if (!snap.exists || (snap.data() || {}).threadId !== threadId) {
        throw new functions.https.HttpsError("not-found", "Message not found.");
      }
      await logRef.set(stamp, { merge: true });
      return { ok: true };
    }
    await ctx.threadRef.set(stamp, { merge: true });
    return { ok: true };
  });

/** Accounts connected before a new webhook field was added get subscribed to it once. */
async function ensureSubscribedFields(docRef, data) {
  if ((data.igSubscribedFields || "") === SUBSCRIBED_FIELDS) return;
  const token = ((data && data.igToken) || "").toString().trim();
  if (!token) return;
  try {
    await subscribeMessages(token);
    await docRef.set({ igSubscribedFields: SUBSCRIBED_FIELDS }, { merge: true });
  } catch (e) {
    console.warn("ensureSubscribedFields", e.message || e);
  }
}

const refreshInstagramTokens = functions
  .region(REGION)
  .pubsub.schedule("every 24 hours")
  .onRun(async () => {
    const tenants = await getDb().collection("tenants").where("igStatus", "==", "connected").get();
    for (const doc of tenants.docs) {
      // eslint-disable-next-line no-await-in-loop
      const data = await maybeRefreshAccount(doc.ref, doc.data() || {});
      // eslint-disable-next-line no-await-in-loop
      await ensureSubscribedFields(doc.ref, data || {});
    }
    const users = await getDb().collection("users").where("igStatus", "==", "connected").get();
    for (const doc of users.docs) {
      // eslint-disable-next-line no-await-in-loop
      const data = await maybeRefreshAccount(doc.ref, doc.data() || {});
      // eslint-disable-next-line no-await-in-loop
      await ensureSubscribedFields(doc.ref, data || {});
    }
    return null;
  });

/** Copies a new Instagram message's photos/videos right after the webhook saves it. */
const copyInstagramMedia = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets, timeoutSeconds: 300, memory: "512MB" })
  .firestore.document(`${IG_MEDIA_JOBS}/{jobId}`)
  .onCreate(async (snap) => {
    await claimAndRunInstagramMediaJob(snap.ref, snap.data() || {});
  });

/** Every 15 minutes: tries again for Instagram photos/videos that haven't saved yet. */
const retryInstagramMedia = functions
  .region(REGION)
  .runWith({ secrets: runtimeSecrets, timeoutSeconds: 300, memory: "512MB" })
  .pubsub.schedule("every 15 minutes")
  .onRun(async () => {
    const due = await getDb()
      .collection(IG_MEDIA_JOBS)
      .where("nextAttemptAt", "<=", admin.firestore.Timestamp.now())
      .limit(25)
      .get();
    const started = Date.now();
    for (const doc of due.docs) {
      if (Date.now() - started > 200000) break;
      // eslint-disable-next-line no-await-in-loop
      await claimAndRunInstagramMediaJob(doc.ref, doc.data() || {});
    }
    return null;
  });

module.exports = {
  copyInstagramMedia,
  retryInstagramMedia,
  markInstagramThreadSeen,
  hideInstagramInboxItem,
  repairInstagramThreadMedia,
  metaInstagramWebhook,
  instagramOAuthCallback,
  startInstagramConnect,
  disconnectInstagram,
  sendClientInstagramMessage,
  refreshInstagramTokens,
  redirectUri,
};
