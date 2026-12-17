/**
 * Website tools for the AI assistant, run against an in-memory stand-in for Firestore.
 *   cd functions && node --test mcpWebsite.test.js
 */
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { execFileSync } = require("child_process");
const path = require("path");
const admin = require("firebase-admin");

process.env.MCP_WEBSITE_EDIT = "shop1,charter1,owner4@example.com";
const mcp = require("./mcp");
const { CATALOG } = require("./mcpWebsite")._test;

/* ── A small in-memory Firestore ── */

const FV = admin.firestore.FieldValue;
let clock = Date.parse("2026-12-14T15:00:00Z");

function makeDb() {
  const docs = new Map();
  const isDelete = (v) => v && typeof v === "object" && typeof v.isEqual === "function" && FV.delete().isEqual(v);
  const isStamp = (v) => v && typeof v === "object" && typeof v.isEqual === "function" && FV.serverTimestamp().isEqual(v);
  const clone = (v) => (v === undefined ? undefined : JSON.parse(JSON.stringify(v, (k, x) => (x instanceof Date ? { __d: x.toISOString() } : x)), (k, x) => (x && x.__d ? new Date(x.__d) : x)));
  const resolve = (data) => {
    const out = {};
    for (const [k, v] of Object.entries(data)) out[k] = isStamp(v) ? new Date((clock += 1000)) : v;
    return out;
  };
  let autoId = 0;
  function docRef(p) {
    return {
      id: p.split("/").pop(),
      path: p,
      collection: (name) => colRef(p + "/" + name),
      async get() { return snapOf(p); },
      async set(data, opts) {
        const cur = opts && opts.merge ? docs.get(p) || {} : {};
        docs.set(p, Object.assign(clone(cur), clone(resolve(data))));
      },
      async update(data) {
        if (!docs.has(p)) throw new Error("No document to update: " + p);
        const cur = clone(docs.get(p));
        for (const [k, v] of Object.entries(data)) {
          if (isDelete(v)) delete cur[k];
          else cur[k] = clone(resolve({ x: v }).x);
        }
        docs.set(p, cur);
      },
      async delete() { docs.delete(p); },
    };
  }
  function snapOf(p) {
    const d = docs.get(p);
    return { id: p.split("/").pop(), exists: !!d, ref: docRef(p), data: () => clone(d) };
  }
  function colRef(p, q) {
    const query = q || { order: null, dir: "asc", lim: 1e9, off: 0, where: [] };
    const api = {
      doc: (id) => docRef(p + "/" + (id || "auto" + ++autoId)),
      orderBy: (f, dir) => colRef(p, { ...query, order: f, dir: dir || "asc" }),
      limit: (n) => colRef(p, { ...query, lim: n }),
      offset: (n) => colRef(p, { ...query, off: n }),
      where: (f, op, v) => colRef(p, { ...query, where: query.where.concat([[f, v]]) }),
      async add(data) { const r = api.doc(); await r.set(data); return r; },
      async get() {
        let rows = [...docs.keys()].filter((k) => k.startsWith(p + "/") && !k.slice(p.length + 1).includes("/")).map(snapOf);
        rows = rows.filter((s) => query.where.every(([f, v]) => s.data()[f] === v));
        if (query.order) rows.sort((a, b) => (a.data()[query.order] > b.data()[query.order] ? 1 : -1) * (query.dir === "desc" ? -1 : 1));
        rows = rows.slice(query.off, query.off + query.lim);
        return { docs: rows, empty: !rows.length, size: rows.length, forEach: (fn) => rows.forEach(fn) };
      },
    };
    return api;
  }
  return {
    _docs: docs,
    collection: (name) => colRef(name),
    async runTransaction(fn) {
      const writes = [];
      const tx = {
        get: (ref) => ref.get(),
        set: (ref, data, opts) => writes.push(() => ref.set(data, opts)),
        update: (ref, data) => writes.push(() => ref.update(data)),
      };
      const out = await fn(tx);
      for (const w of writes) await w();
      return out;
    },
  };
}

/* ── Shops ── */

const STONECUT = {
  ownerUid: "owner1",
  slug: "test-shop",
  industry: "barber",
  timeZone: "America/Chicago",
  webThemeId: "stonecut-v1",
  webColorPaletteId: "original",
  backgroundColor: "#060604",
  primaryColor: "#C0221A",
  textColor: "#E8E0D0",
  tagline: "Sharp lines.",
  aboutText: "We cut hair.",
  webCopyOverrides: { "wc.stonecut.navBook": "Book it" },
  webSurfaceColors: { hero: "#111111" },
};

function setup(extra) {
  const db = makeDb();
  mcp._test.setDb(db);
  db._docs.set("tenants/shop1", JSON.parse(JSON.stringify(Object.assign({}, STONECUT, extra))));
  db._docs.set("tenants/charter1", { ownerUid: "owner2", slug: "boat", subscriptionPlan: "charter", webThemeId: "charter-v1" });
  db._docs.set("tenants/other", { ownerUid: "owner3", slug: "other", webThemeId: "luxe-v1" });
  db._docs.set("mcpKeys/key1", { uid: "owner1", tenantId: "shop1" });
  db._docs.set("mcpKeys/key2", { uid: "owner2", tenantId: "charter1" });
  db._docs.set("mcpKeys/key3", { uid: "owner3", tenantId: "other" });
  return db;
}

const AUTH = { uid: "owner1", tenantId: "shop1", keyId: "key1", keyName: "Claude", actions: true };
let rpcId = 0;

async function call(name, args, auth) {
  const out = await mcp._test.handleRpc(
    { jsonrpc: "2.0", id: ++rpcId, method: "tools/call", params: { name, arguments: args || {} } },
    auth || AUTH,
    {}
  );
  if (out.error) return { error: out.error.message };
  const text = out.result.content[0].text;
  let body;
  try { body = JSON.parse(text); } catch (e) { body = text; }
  return { isError: !!out.result.isError, body };
}

/** Preview, then approve with the code from the preview. */
async function approve(name, args, auth) {
  const first = await call(name, args, auth);
  assert.equal(first.isError, false, JSON.stringify(first.body));
  assert.equal(first.body.status, "needs_owner_approval");
  const second = await call(name, Object.assign({}, args, { confirm_code: first.body.confirm_code }), auth);
  return { preview: first.body.preview, result: second };
}

const tenant = (db, id) => db._docs.get("tenants/" + (id || "shop1"));
const versions = (db) => [...db._docs.keys()].filter((k) => k.startsWith("tenants/shop1/siteVersions/"));

/* ── Tests ── */

test("the catalog matches the website editor", () => {
  const out = execFileSync("node", [path.join(__dirname, "..", "scripts", "build-website-catalog.js"), "--check"], { encoding: "utf8" });
  assert.match(out, /up to date/);
});

test("website tools only show for shops that have them turned on", async () => {
  setup();
  const list = async (auth) => (await mcp._test.handleRpc({ jsonrpc: "2.0", id: 1, method: "tools/list" }, auth, {})).result.tools.map((t) => t.name);
  assert.ok((await list(AUTH)).includes("update_website_style"));
  const other = await list({ uid: "owner3", tenantId: "other", keyId: "key3", actions: true });
  assert.ok(!other.includes("update_website_style"));
  assert.ok(other.includes("get_website_info"));
  const blocked = await call("get_website_design", {}, { uid: "owner3", tenantId: "other", keyId: "key3", actions: true });
  assert.match(blocked.error, /Unknown tool/);
});

test("the setting can name an owner by email", async () => {
  const db = setup();
  db._docs.set("tenants/byEmail", { ownerUid: "owner4", slug: "by-email", webThemeId: "luxe-v1" });
  db._docs.set("users/owner4", { email: "Owner4@Example.com", tenantId: "byEmail" });
  db._docs.set("users/owner3", { email: "someone@example.com", tenantId: "other" });
  const byEmail = await call("get_website_design", {}, { uid: "owner4", tenantId: "byEmail", keyId: "k4", actions: true });
  assert.equal(byEmail.body.template.now, "Luxe");
  const notListed = await call("get_website_design", {}, { uid: "owner3", tenantId: "other", keyId: "key3", actions: true });
  assert.match(notListed.error, /Unknown tool/);
});

test("get_website_design lists the template's text spots and choices", async () => {
  setup();
  const { body } = await call("get_website_design");
  assert.equal(body.template.now, "Stonecut");
  assert.ok(!body.template.choices.some((c) => c.template === "charter"));
  const spots = body.text.map((s) => s.spot);
  assert.ok(spots.includes("wc.stonecut.heroBook"));
  assert.ok(spots.includes("aboutText"));
  assert.ok(spots.includes("seoTitle"));
  assert.ok(!spots.includes("wc.stonecut.aboutBio"), "about is changed through aboutText");
  assert.ok(!spots.some((s) => s.startsWith("wc.luxe.")), "other templates' spots are left out");
  assert.equal(body.text.find((s) => s.spot === "wc.stonecut.navBook").now, "Book it");
  assert.equal(body.text.find((s) => s.spot === "wc.stonecut.heroBook").now, "Book a session");
  const headline = body.text.find((s) => s.spot === "wc.stonecut.heroTitle");
  assert.ok(headline, "the headline has its own spot");
  assert.match(headline.label, /^Headline/);
  assert.match(body.text.find((s) => s.spot === "wc.site.displayName").label, /business's name/);
  assert.ok(body.colors.paletteChoices.length > 10);
  assert.ok(body.colors.accentChoices.length > 0);
});

test("text changes wait for approval, keep other text, and save a version", async () => {
  const db = setup();
  const args = {
    changes: [
      { spot: "wc.stonecut.heroBook", text: "<b>Grab</b> a chair" },
      { spot: "aboutText", text: "Nashville's calmest chair." },
      { spot: "siteAnnouncementText", text: "Closed Dec 25" },
      { spot: "seoTitle", text: "Test Shop | Barbershop in Nashville" },
    ],
  };
  const first = await call("update_website_text", args);
  assert.match(first.body.preview, /"Book a session" → "Grab a chair"/);
  assert.equal(tenant(db).aboutText, "We cut hair.", "nothing saved before approval");

  const { result } = await approve("update_website_text", args);
  assert.equal(result.isError, false, JSON.stringify(result.body));
  const t = tenant(db);
  assert.equal(t.webCopyOverrides["wc.stonecut.heroBook"], "Grab a chair", "tags are stripped");
  assert.equal(t.webCopyOverrides["wc.stonecut.navBook"], "Book it", "other text is kept");
  assert.equal(t.aboutText, "Nashville's calmest chair.");
  assert.equal(t.siteAnnouncementEnabled, true);
  assert.equal(t.seoTitle, "Test Shop | Barbershop in Nashville");
  const v = versions(db).map((k) => db._docs.get(k));
  assert.equal(v.length, 1);
  assert.equal(v[0].before.aboutText, "We cut hair.");
  assert.ok(v[0].missing.includes("seoTitle"));
});

test("text changes reject unknown spots, other templates' spots, and text that's too long", async () => {
  setup();
  for (const spot of ["ownerUid", "wc.luxe.heroCta", "stripeAccountId"]) {
    const r = await call("update_website_text", { changes: [{ spot, text: "x" }] });
    assert.equal(r.isError, true, spot);
  }
  const long = await call("update_website_text", { changes: [{ spot: "wc.stonecut.navBook", text: "x".repeat(301) }] });
  assert.match(long.body, /at most 300/);
});

test("a long website name works but the preview warns it gets shortened on phones", async () => {
  const db = setup();
  const name = "The Wellington Street Barber and Grooming Company";
  const first = await call("update_website_text", { changes: [{ spot: "wc.site.displayName", text: name }] });
  assert.match(first.body.preview, /shortened with … in the header on phones/);
  const short = await call("update_website_text", { changes: [{ spot: "wc.site.displayName", text: "Stone Cut" }] });
  assert.doesNotMatch(short.body.preview, /shortened/);
  assert.equal(tenant(db).webCopyOverrides["wc.site.displayName"], undefined);
});

test("use_default removes the custom wording", async () => {
  const db = setup();
  await approve("update_website_text", { changes: [{ spot: "wc.stonecut.navBook", use_default: true }] });
  assert.ok(!("wc.stonecut.navBook" in tenant(db).webCopyOverrides));
});

test("template switch with a palette sets the template, its palette colors, and clears spot colors", async () => {
  const db = setup();
  const luxe = CATALOG.palettes.families.luxe.palettes[3];
  const { preview, result } = await approve("update_website_style", { template: "Luxe", palette: luxe[1] });
  assert.match(preview, /Stonecut → Luxe/);
  assert.equal(result.isError, false, JSON.stringify(result.body));
  const t = tenant(db);
  assert.equal(t.webThemeId, "luxe-v1");
  assert.equal(t.resolvedWebThemeId, "luxe-v1");
  assert.equal(t.webColorPaletteId, luxe[0]);
  assert.equal(t.backgroundColor, luxe[4][0]);
  assert.deepEqual(t.webSurfaceColors, {});
});

test("switching to Classic uses the business type's Classic id", async () => {
  const db = setup();
  await approve("update_website_style", { template: "classic" });
  assert.equal(tenant(db).webThemeId, "barber-shop-v1");
  assert.equal(tenant(db).backgroundColor, CATALOG.templateColors.classic.c[0]);
});

test("accent and single colors", async () => {
  const db = setup();
  const accent = CATALOG.palettes.families.stonecut.accents[0];
  await approve("update_website_style", { accent: accent[1], colors: { textColor: "#f5edd8" } });
  const t = tenant(db);
  assert.equal(t.primaryColor, accent[2]);
  assert.equal(t.textColor, "#F5EDD8");
  assert.equal(t.backgroundColor, "#060604", "the rest of the palette is kept");
  const bad = await call("update_website_style", { colors: { textColor: "red" } });
  assert.equal(bad.isError, true);
  const notAColor = await call("update_website_style", { colors: { ownerUid: "#000000" } });
  assert.equal(notAColor.isError, true);
  const luxeAccent = await call("update_website_style", { template: "luxe", accent: "gold" });
  assert.equal(luxeAccent.isError, true, "Luxe has no accents");
});

test("charter shops can only use Charter, and others can't use it", async () => {
  const db = setup();
  const r = await call("update_website_style", { template: "charter" });
  assert.equal(r.isError, true);
  const charterAuth = { uid: "owner2", tenantId: "charter1", keyId: "key2", keyName: "x", actions: true };
  const design = await call("get_website_design", {}, charterAuth);
  assert.deepEqual(design.body.template.choices.map((c) => c.template), ["charter"]);
  const toLuxe = await call("update_website_style", { template: "luxe" }, charterAuth);
  assert.equal(toLuxe.isError, true);
  assert.equal(tenant(db, "charter1").webThemeId, "charter-v1");
});

test("undo puts every saved field back, and the undo can be undone", async () => {
  const db = setup();
  const original = JSON.parse(JSON.stringify(tenant(db)));
  await approve("update_website_style", { template: "blade" });
  await approve("update_website_text", { changes: [{ spot: "seoDescription", text: "New" }] });
  assert.equal(tenant(db).seoDescription, "New");

  // Undo the last change, then the one before it.
  await approve("restore_website_version", {});
  assert.ok(!("seoDescription" in tenant(db)), "a field that didn't exist is removed again");
  assert.equal(tenant(db).webThemeId, "blade-v1");
  const list = await call("list_website_versions");
  assert.equal(list.body.count, 3);
  const firstChange = list.body.versions.find((v) => v.before.startsWith("Style"));
  await approve("restore_website_version", { version_id: firstChange.version_id });
  for (const k of CATALOG.historyKeys) assert.deepEqual(tenant(db)[k], original[k], k);

  const missing = await call("restore_website_version", { version_id: "nope" });
  assert.equal(missing.isError, true);
});

test("read-only connections and staff can't change the website", async () => {
  const db = setup();
  const readOnly = await call("update_website_text", { changes: [{ spot: "aboutText", text: "x" }] }, Object.assign({}, AUTH, { actions: false }));
  assert.match(readOnly.body, /Actions are turned off/);
  db._docs.set("mcpKeys/staff", { uid: "staff1", tenantId: "shop1" });
  const staff = await call("get_website_design", {}, { uid: "staff1", tenantId: "shop1", keyId: "staff", keyName: "x", actions: true });
  assert.match(staff.body, /Only the shop owner/);
});

test("a confirm code only works once and only for its own tool", async () => {
  const db = setup();
  const args = { changes: [{ spot: "aboutText", text: "Once" }] };
  const first = await call("update_website_text", args);
  const wrongTool = await call("update_website_style", { template: "luxe", confirm_code: first.body.confirm_code });
  assert.equal(wrongTool.isError, true);
  await call("update_website_text", Object.assign({}, args, { confirm_code: first.body.confirm_code }));
  const again = await call("update_website_text", Object.assign({}, args, { confirm_code: first.body.confirm_code }));
  assert.match(again.body, /already done/);
  assert.equal(versions(db).length, 1);
});
