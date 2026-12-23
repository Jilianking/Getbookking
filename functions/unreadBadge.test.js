const test = require("node:test");
const assert = require("node:assert/strict");
const { countUnreadThreads, countNewRequests, threadKey } = require("./unreadBadge");

const ms = (n) => ({ toMillis: () => n });
const studio = { uid: "owner", isStudio: true };

test("a client message after the read time is unread", () => {
  const threads = [{ id: "t1", data: { lastInboundAt: ms(2000) } }];
  assert.equal(countUnreadThreads(threads, { ...studio, readMap: { t1: 1000 }, readSince: 500 }), 1);
});

test("read, replied and older-than-read-since conversations don't count", () => {
  const threads = [
    { id: "read", data: { lastInboundAt: ms(2000) } },
    { id: "replied", data: { lastInboundAt: ms(2000), lastOutboundAt: ms(2500) } },
    { id: "old", data: { lastInboundAt: ms(400) } },
  ];
  const out = countUnreadThreads(threads, { ...studio, readMap: { read: 3000 }, readSince: 500 });
  assert.equal(out, 0);
});

test("marked as unread counts even when older", () => {
  const threads = [{ id: "t1", data: { lastInboundAt: ms(900) } }];
  assert.equal(countUnreadThreads(threads, { ...studio, readMap: { t1: -1 }, readSince: 500 }), 1);
});

test("keys with dots or slashes match the app's key", () => {
  assert.equal(threadKey("ig:123/a.b"), "ig:123_a_b");
  const threads = [{ id: "ig:1.2", data: { lastInboundAt: ms(2000) } }];
  assert.equal(countUnreadThreads(threads, { ...studio, readMap: { "ig:1_2": 3000 }, readSince: 500 }), 0);
});

test("the studio inbox leaves out teammate lines; a teammate sees only their own", () => {
  const threads = [
    { id: "studio", data: { lastInboundAt: ms(2000) } },
    { id: "mine", data: { lastInboundAt: ms(2000), smsLineScope: "member", assignedMemberUid: "artist" } },
    { id: "theirs", data: { lastInboundAt: ms(2000), smsLineScope: "member", assignedMemberUid: "other" } },
  ];
  const base = { readMap: {}, readSince: 500 };
  assert.equal(countUnreadThreads(threads, { ...base, uid: "owner", isStudio: true }), 1);
  assert.equal(countUnreadThreads(threads, { ...base, uid: "artist", isStudio: false }), 1);
});

test("hidden conversations stay out until a newer message", () => {
  const hidden = { id: "h", data: { lastInboundAt: ms(2000), lastMessageAt: ms(2000), hiddenAt: ms(3000) } };
  const back = { id: "b", data: { lastInboundAt: ms(4000), lastMessageAt: ms(4000), hiddenAt: ms(3000) } };
  assert.equal(countUnreadThreads([hidden, back], { ...studio, readMap: {}, readSince: 500 }), 1);
});

test("only new, unread booking requests count", () => {
  const out = countNewRequests([
    { status: "NEW" },
    { status: "new", readAt: ms(1) },
    { status: "confirmed" },
    { status: " New " },
  ]);
  assert.equal(out, 2);
});
