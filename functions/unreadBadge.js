/**
 * The number shown on the app icon for one person: conversations they haven't read plus new
 * booking requests waiting for them. Same rules as the iPhone app (MessageReadState.swift and
 * AdminRootView.badgeCount), so the number doesn't jump when the app opens.
 *
 * Reads are per person: users/{uid}.smsThreadRead (conversation key -> when read, ms) and
 * users/{uid}.smsReadSince. A conversation is unread when the client's last message is newer than
 * the latest of: when they read it, the "read since" time, and the shop's last reply.
 */

const admin = require("firebase-admin");

const THREAD_LIMIT = 300;
const REQUEST_LIMIT = 200;

function toMs(value) {
  if (!value) return 0;
  if (typeof value === "number") return value;
  if (typeof value.toMillis === "function") return value.toMillis();
  return 0;
}

/** Same key the app and web use for a conversation. */
function threadKey(docId) {
  return String(docId || "").replace(/[./\\[\]*~]/g, "_");
}

/**
 * Whether this person sees the conversation in their inbox: the studio inbox for the owner and
 * managers, their own line for a teammate. Hidden ("Delete from Get Bookking") ones are left out
 * until a newer message arrives.
 */
function threadVisibleTo(thread, { uid, isStudio }) {
  const hiddenAt = toMs(thread.hiddenAt);
  if (hiddenAt) {
    const last = toMs(thread.lastMessageAt);
    if (!last || last <= hiddenAt) return false;
  }
  const scope = String(thread.smsLineScope || "").trim().toLowerCase();
  const assigned = String(thread.assignedMemberUid || "").trim();
  if (isStudio) return scope !== "member" && !assigned;
  return !!assigned && assigned === uid;
}

function threadIsUnread(thread, docId, readMap, readSince) {
  const inbound = toMs(thread.lastInboundAt);
  if (!inbound) return false;
  const value = readMap[threadKey(docId)];
  if (value === -1) return true;
  const seen = Math.max(Number(value) || 0, readSince, toMs(thread.lastOutboundAt));
  return seen > 0 && inbound > seen;
}

/** Pure counting, so it can be tested without Firestore. */
function countUnreadThreads(threadDocs, { uid, isStudio, readMap, readSince }) {
  let n = 0;
  for (const { id, data } of threadDocs) {
    if (!threadVisibleTo(data, { uid, isStudio })) continue;
    if (threadIsUnread(data, id, readMap || {}, readSince || 0)) n += 1;
  }
  return n;
}

function countNewRequests(requestDocs) {
  let n = 0;
  for (const data of requestDocs) {
    const status = String(data.status || "").trim().toLowerCase();
    if (status === "new" && !data.readAt) n += 1;
  }
  return n;
}

/**
 * The icon number for one person, or null when it can't be worked out (the push is then sent
 * without a number, leaving the icon as it was).
 */
async function unreadBadgeFor(uid) {
  try {
    const db = admin.firestore();
    const userSnap = await db.collection("users").doc(uid).get();
    if (!userSnap.exists) return null;
    const user = userSnap.data() || {};
    const tenantId = String(user.tenantId || "").trim();
    if (!tenantId) return null;

    const tenantRef = db.collection("tenants").doc(tenantId);
    const tenantSnap = await tenantRef.get();
    const ownerUid = String((tenantSnap.data() || {}).ownerUid || "").trim();
    const role = String(user.accessRole || user.role || "").toLowerCase();
    const isStudio = uid === ownerUid || role === "owner" || role === "manager";

    const readMap = user.smsThreadRead && typeof user.smsThreadRead === "object" ? user.smsThreadRead : {};
    const readSince = Number(user.smsReadSince) || 0;

    let unread = 0;
    // Only conversations with a client message after "read since" can be unread.
    if (readSince > 0) {
      const threadSnap = await tenantRef
        .collection("smsThreads")
        .where("lastInboundAt", ">", admin.firestore.Timestamp.fromMillis(readSince))
        .limit(THREAD_LIMIT)
        .get();
      unread += countUnreadThreads(
        threadSnap.docs.map((d) => ({ id: d.id, data: d.data() || {} })),
        { uid, isStudio, readMap, readSince }
      );
    }
    if (isStudio) {
      const reqSnap = await tenantRef
        .collection("bookingRequests")
        .where("status", "in", ["NEW", "new"])
        .limit(REQUEST_LIMIT)
        .get();
      unread += countNewRequests(reqSnap.docs.map((d) => d.data() || {}));
    }
    return unread;
  } catch (e) {
    console.warn("unreadBadgeFor", uid, e.message || e);
    return null;
  }
}

module.exports = { unreadBadgeFor, countUnreadThreads, countNewRequests, threadKey };
