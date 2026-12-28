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

/* ── Layout tool ── */

test("get_website_design lists layouts, sections, header, buttons, and footer for the template", async () => {
  setup({ webBlocks: { "blk-faq1": { type: "faq", page: "home", count: 3 }, "blk-in1": { type: "inline", page: "home", section: "about" } } });
  const { body } = await call("get_website_design");
  const slots = body.layouts.map((l) => l.slot);
  assert.ok(slots.includes("header") && slots.includes("hero") && slots.includes("footer") && slots.includes("shop"));
  assert.ok(!slots.includes("promo") && !slots.includes("gallery"), "Stonecut has no promo or gallery");
  const header = body.layouts.find((l) => l.slot === "header");
  assert.ok(!header.choices.some((c) => c.startsWith("book")), "Stonecut hides the Name and Book header");
  assert.equal(body.layouts.find((l) => l.slot === "footer").now, "split", "Stonecut's footer default");
  assert.deepEqual(body.layouts.find((l) => l.slot === "shop").align.choices, ["left", "center", "right"]);
  assert.deepEqual(body.sections.order.map((s) => s.section), ["services", "shop", "about", "location", "team", "blk-faq1"]);
  assert.equal(body.sections.order.find((s) => s.section === "blk-faq1").added, true);
  assert.equal(body.text_boxes.length, 1);
  assert.equal(body.added_sections[0].type, "faq");
  assert.equal(body.header.brand, "name");
  assert.equal(body.header.show_cart, true);
  assert.ok(body.buttons.some((b) => b.button === "wc.stonecut.navBook" && b.look === "solid"));
  assert.ok(!body.buttons.some((b) => b.button.startsWith("wc.luxe.")));
  assert.equal(body.footer.sharedFooter, false);
});

test("layout changes preview first, then save only the layout fields, and undo restores them", async () => {
  const db = setup({ webSectionLayouts: { hero: "overlay" } });
  const args = {
    layouts: [{ slot: "hero", layout: "split", align: "center" }, { slot: "shop", layout: "three" }],
    sections: { hide: ["team"], order: ["shop", "services", "about", "location", "team"] },
    header: { brand: "name", show_cart: false, logo_size: 48 },
    button_looks: [{ button: "wc.stonecut.heroBook", look: "pill" }],
    footer: { use_shared_footer: true, show_hours: true, instagram: "@stonecutnash", facebook: "stonecutnash", links: [{ label: "Gift cards", url: "stonecut.com/gifts" }] },
  };
  const first = await call("update_website_layout", args);
  assert.match(first.body.preview, /Hero layout: overlay → split/);
  assert.match(first.body.preview, /Hide Team section/);
  assert.equal(tenant(db).webHeaderCart, undefined, "nothing saved before approval");
  const before = JSON.parse(JSON.stringify(tenant(db)));

  const { result } = await approve("update_website_layout", args);
  assert.equal(result.isError, false, JSON.stringify(result.body));
  const t = tenant(db);
  assert.deepEqual(t.webSectionLayouts, { hero: "split", heroAlign: "center", shop: "three" });
  assert.deepEqual(t.webPage.home.order, ["shop", "services", "about", "location", "team"]);
  assert.equal(t.webPage.home.sections.team.hidden, true);
  assert.equal(t.webHeaderCart, false);
  assert.equal(t.webLogoHeight, 48);
  assert.deepEqual(t.webButtonStyles, { "wc.stonecut.heroBook": "pill" });
  assert.equal(t.webFooter.enabled, true);
  assert.equal(t.webFooter.showHours, true);
  assert.equal(t.webFooter.facebook, "stonecutnash");
  assert.deepEqual(t.webFooter.links, [{ label: "Gift cards", url: "stonecut.com/gifts" }]);
  assert.equal(t.instagramHandle, "stonecutnash");
  assert.equal(t.aboutText, "We cut hair.", "words are untouched");

  await approve("restore_website_version", {});
  for (const k of CATALOG.historyKeys) assert.deepEqual(tenant(db)[k], before[k], k);
});

test("layout changes keep other saved layouts, and show brings a section back", async () => {
  const db = setup({
    webSectionLayouts: { about: "stack", heroAlign: "left" },
    webPage: { home: { order: [], sections: { team: { hidden: true } } } },
  });
  await approve("update_website_layout", { layouts: [{ slot: "shop", layout: "list" }], sections: { show: ["team"] } });
  const t = tenant(db);
  assert.deepEqual(t.webSectionLayouts, { about: "stack", heroAlign: "left", shop: "list" });
  assert.ok(!t.webPage.home.sections.team.hidden);
});

test("layout changes refuse choices the template doesn't have", async () => {
  const db = setup();
  const bad = [
    [{ layouts: [{ slot: "promo", layout: "stack" }] }, /isn't a section with layouts/],
    [{ layouts: [{ slot: "header", layout: "book" }] }, /Header layouts on Stonecut/],
    [{ layouts: [{ slot: "hero", layout: "spiral" }] }, /Hero layouts on Stonecut/],
    [{ layouts: [{ slot: "footer", align: "center" }] }, /no alignment/],
    [{ layouts: [{ slot: "hero", align: "middle" }] }, /left, center, right/],
    [{ sections: { hide: ["nope"] } }, /isn't a home page section/],
    [{ sections: { order: ["shop", "shop"] } }, /twice/],
    [{ header: { brand: "logo" } }, /no logo uploaded/],
    [{ header: { logo_size: 200 } }, /24 to 96/],
    [{ button_looks: [{ button: "wc.luxe.heroCta", look: "pill" }] }, /isn't a button on this template/],
    [{ button_looks: [{ button: "wc.stonecut.navBook", look: "neon" }] }, /solid, outline, pill, link/],
    [{ footer: { show_hours: true } }, /Get Bookking footer/],
    [{ footer: { use_shared_footer: true, links: [{ label: "Bad", url: "not a url" }] } }, /web address/],
    [{}, /Nothing to change/],
  ];
  for (const [args, re] of bad) {
    const r = await call("update_website_layout", args);
    assert.equal(r.isError, true, JSON.stringify(args));
    assert.match(String(r.body), re, JSON.stringify(args));
  }
  assert.equal(tenant(db).webSectionLayouts, undefined);
});

test("a section with a photo can't take a layout change, and solid clears a button look", async () => {
  const db = setup({
    webSectionPhotos: { about: { url: "https://example.com/a.jpg", side: "left" } },
    webButtonStyles: { "wc.stonecut.navBook": "outline" },
  });
  const photo = await call("update_website_layout", { layouts: [{ slot: "about", layout: "stack" }] });
  assert.match(String(photo.body), /has a photo set/);
  await approve("update_website_layout", { button_looks: [{ button: "wc.stonecut.navBook", look: "solid" }] });
  assert.deepEqual(tenant(db).webButtonStyles, {});
});

test("charter shops can't change layouts here", async () => {
  setup();
  const charterAuth = { uid: "owner2", tenantId: "charter1", keyId: "key2", keyName: "Claude", actions: true };
  const r = await call("update_website_layout", { layouts: [{ slot: "hero", layout: "split" }] }, charterAuth);
  assert.equal(r.isError, true);
  assert.match(String(r.body), /Charter shops/);
});

/* ── Sections, text boxes, products, photos ── */

const productDoc = (db, id) => db._docs.get("tenants/shop1/products/" + id);
function addProducts(db) {
  db._docs.set("tenants/shop1/products/p1", { name: "Pomade", price: 24, isActive: true, sortOrder: 0 });
  db._docs.set("tenants/shop1/products/p2", { name: "Beard oil", price: 18, salePrice: 15, isActive: true, sortOrder: 1 });
  db._docs.set("tenants/shop1/products/p3", { name: "Comb", price: 8, isActive: false });
}

test("adding a section and text boxes saves the same fields the app saves, and undo removes them", async () => {
  const db = setup();
  const before = JSON.parse(JSON.stringify(tenant(db)));
  const args = {
    add: [
      { type: "text", title: "Christmas hours", body: "Open until 4pm on Dec 24. Closed Dec 25.", after: "services" },
      { type: "faq", title: "Gift card questions", items: [{ question: "Do they expire?", answer: "No." }, { question: "Can I buy one online?", answer: "Yes, ask us." }] },
    ],
    text_boxes: { add: [{ section: "shop", at: "start", text: "Holiday gift sets are in." }, { section: "about", text: "Merry Christmas from the shop.", align: "center" }] },
  };
  const first = await call("update_website_sections", args);
  assert.match(first.body.preview, /Add a Text box section "Christmas hours" after Services/);
  assert.match(first.body.preview, /Add a text box at the start of the Shop section/);
  assert.equal(tenant(db).webBlocks, undefined, "nothing saved before approval");

  const { result } = await approve("update_website_sections", args);
  assert.equal(result.isError, false, JSON.stringify(result.body));
  const t = tenant(db);
  const ids = Object.keys(t.webBlocks);
  const textId = ids.find((id) => t.webBlocks[id].type === "text");
  const faqId = ids.find((id) => t.webBlocks[id].type === "faq");
  assert.match(textId, /^blk-[a-z0-9]{1,24}$/);
  assert.deepEqual(t.webBlocks[textId], { type: "text", page: "home" });
  assert.deepEqual(t.webBlocks[faqId], { type: "faq", page: "home", count: 2 });
  assert.equal(t.webCopyOverrides["wc.block." + textId + ".title"], "Christmas hours");
  assert.equal(t.webCopyOverrides["wc.block." + faqId + ".q2"], "Can I buy one online?");
  assert.equal(t.webCopyOverrides["wc.stonecut.navBook"], "Book it", "other words are kept");
  assert.deepEqual(t.webPage.home.order, ["services", textId, "shop", "about", "location", "team", faqId]);
  const boxes = ids.filter((id) => t.webBlocks[id].type === "inline");
  assert.equal(boxes.length, 2);
  const shopBox = boxes.find((id) => t.webBlocks[id].section === "shop");
  assert.deepEqual(t.webBlocks[shopBox], { type: "inline", page: "home", section: "shop", anchor: "", pos: "before", index: 0 });
  const aboutBox = boxes.find((id) => t.webBlocks[id].section === "about");
  assert.deepEqual(t.webBlocks[aboutBox], { type: "inline", page: "home", section: "about", anchor: "end", pos: "after", index: 0, textAlign: "center" });
  assert.match(t.webBlocks[shopBox] && ids.includes(shopBox) ? shopBox : "", /^blk-[a-z0-9]{1,24}$/);
  assert.equal(t.webCopyOverrides["wc.block." + shopBox + ".body"], "Holiday gift sets are in.");

  const design = await call("get_website_design");
  assert.equal(design.body.added_sections.length, 2);
  assert.equal(design.body.text_boxes.length, 2);
  assert.equal(design.body.text_boxes.find((b) => b.id === shopBox).at, "start");

  await approve("restore_website_version", {});
  for (const k of CATALOG.historyKeys) assert.deepEqual(tenant(db)[k], before[k], k);
});

test("editing and removing added sections and text boxes cleans up their words", async () => {
  const db = setup({
    webBlocks: {
      "blk-aa1": { type: "faq", page: "home", count: 3 },
      "blk-bb2": { type: "inline", page: "home", section: "blk-aa1", anchor: "end", pos: "after", index: 0 },
      "blk-cc3": { type: "inline", page: "home", section: "shop", anchor: "end", pos: "after", index: 0 },
    },
    webCopyOverrides: {
      "wc.block.blk-aa1.title": "Questions", "wc.block.blk-aa1.q1": "A", "wc.block.blk-aa1.a1": "a", "wc.block.blk-aa1.q2": "B", "wc.block.blk-aa1.a2": "b",
      "wc.block.blk-aa1.q3": "C", "wc.block.blk-aa1.a3": "c", "wc.block.blk-bb2.body": "In faq", "wc.block.blk-cc3.body": "On shop",
    },
    webPage: { home: { order: ["services", "blk-aa1"], sections: { "blk-aa1": { hidden: true } } } },
  });
  await approve("update_website_sections", { edit: [{ section: "blk-aa1", items: [{ question: "Only one", answer: "Yes." }] }], text_boxes: { edit: [{ id: "blk-cc3", text: "On shop, updated" }] } });
  let t = tenant(db);
  assert.equal(t.webBlocks["blk-aa1"].count, 1);
  assert.equal(t.webCopyOverrides["wc.block.blk-aa1.q1"], "Only one");
  assert.ok(!("wc.block.blk-aa1.q2" in t.webCopyOverrides) && !("wc.block.blk-aa1.a3" in t.webCopyOverrides), "extra items lose their words");
  assert.equal(t.webCopyOverrides["wc.block.blk-cc3.body"], "On shop, updated");

  await approve("update_website_sections", { remove: ["blk-aa1"] });
  t = tenant(db);
  assert.ok(!t.webBlocks["blk-aa1"] && !t.webBlocks["blk-bb2"], "the section and the box inside it are gone");
  assert.ok(t.webBlocks["blk-cc3"], "other boxes stay");
  assert.ok(!Object.keys(t.webCopyOverrides).some((k) => k.startsWith("wc.block.blk-aa1.") || k.startsWith("wc.block.blk-bb2.")));
  assert.equal(t.webCopyOverrides["wc.block.blk-cc3.body"], "On shop, updated");
  assert.ok(!t.webPage.home.order.includes("blk-aa1"));
  assert.ok(!t.webPage.home.sections["blk-aa1"]);
});

test("section changes refuse bad input", async () => {
  setup({ webBlocks: { "blk-x1": { type: "text", page: "home" } } });
  const bad = [
    [{ remove: ["services"] }, /isn't a section you can remove/],
    [{ edit: [{ section: "services", title: "x" }] }, /isn't an added section/],
    [{ add: [{ type: "banner", title: "x" }] }, /text, custom, faq, policies, hours/],
    [{ add: [{ type: "text", title: "x" }] }, /needs a body/],
    [{ add: [{ type: "faq", title: "x" }] }, /needs items/],
    [{ add: [{ type: "text", body: "x".repeat(2100) }] }, /at most 2000/],
    [{ add: [{ type: "text", body: "hi", after: "nope" }] }, /isn't a section on the home page/],
    [{ text_boxes: { add: [{ section: "nope", text: "hi" }] } }, /isn't a home page section/],
    [{ text_boxes: { add: [{ section: "shop", text: "hi", at: "middle" }] } }, /start or end/],
    [{ text_boxes: { add: [{ section: "shop", text: "   " }] } }, /needs words/],
    [{ text_boxes: { edit: [{ id: "services", text: "hi" }] } }, /isn't a text box/],
    [{}, /Nothing to change/],
  ];
  for (const [args, re] of bad) {
    const r = await call("update_website_sections", args);
    assert.equal(r.isError, true, JSON.stringify(args));
    assert.match(String(r.body), re, JSON.stringify(args));
  }
  const many = { add: Array.from({ length: 8 }, () => ({ type: "text", body: "x" })) };
  assert.match(String((await call("update_website_sections", many)).body), /up to 8 added sections/);
});

test("products: sale price, hide, and order save to the products and undo restores them", async () => {
  const db = setup();
  addProducts(db);
  const design = await call("get_website_design");
  assert.deepEqual(design.body.products.map((p) => p.id), ["p1", "p2", "p3"]);
  assert.equal(design.body.products[1].sale_price, 15);

  const args = {
    changes: [{ product: "Pomade", sale_price: 19.5 }, { product: "p2", sale_price: null }, { product: "Comb", visible: true }],
    order: ["Comb", "Pomade"],
  };
  const first = await call("update_website_products", args);
  assert.match(first.body.preview, /Pomade: \$24.00 → sale \$19.50/);
  assert.match(first.body.preview, /Beard oil: sale ends/);
  assert.equal(productDoc(db, "p1").salePrice, undefined, "nothing saved before approval");

  const { result } = await approve("update_website_products", args);
  assert.equal(result.isError, false, JSON.stringify(result.body));
  assert.equal(productDoc(db, "p1").salePrice, 19.5);
  assert.ok(!("salePrice" in productDoc(db, "p2")));
  assert.equal(productDoc(db, "p3").isActive, true);
  assert.equal(productDoc(db, "p3").sortOrder, 0);
  assert.equal(productDoc(db, "p1").sortOrder, 1);
  assert.equal(productDoc(db, "p2").sortOrder, 2);

  await approve("restore_website_version", {});
  assert.ok(!("salePrice" in productDoc(db, "p1")));
  assert.equal(productDoc(db, "p2").salePrice, 15);
  assert.equal(productDoc(db, "p3").isActive, false);
  assert.ok(!("sortOrder" in productDoc(db, "p3")), "a field that wasn't there is removed again");
  assert.equal(productDoc(db, "p1").sortOrder, 0);
});

test("product changes refuse bad input", async () => {
  const db = setup();
  const none = await call("update_website_products", { changes: [{ product: "x", sale_price: 1 }] });
  assert.match(String(none.body), /no products yet/);
  addProducts(db);
  const bad = [
    [{ changes: [{ product: "Nope", sale_price: 5 }] }, /No product matches/],
    [{ changes: [{ product: "Pomade", sale_price: 30 }] }, /lower than its price/],
    [{ changes: [{ product: "Pomade", sale_price: "cheap" }] }, /number like/],
    [{ changes: [{ product: "Pomade" }] }, /sale_price and\/or visible/],
    [{ order: ["Pomade", "Pomade"] }, /twice/],
    [{}, /Nothing to change/],
  ];
  for (const [args, re] of bad) {
    const r = await call("update_website_products", args);
    assert.equal(r.isError, true, JSON.stringify(args));
    assert.match(String(r.body), re, JSON.stringify(args));
  }
});

test("photos: reorder, move between lists, and remove, with undo", async () => {
  const db = setup({
    featuredWorkImages: ["https://x.test/a.jpg", "https://x.test/b.jpg"],
    galleryImages: ["https://x.test/c.jpg", "https://x.test/d.jpg", "https://x.test/e.jpg"],
  });
  const design = await call("get_website_design");
  assert.deepEqual(design.body.photos.featured.map((p) => p.ref), ["featured:1", "featured:2"]);
  assert.equal(design.body.photos.gallery[2].file, "e.jpg");

  await approve("update_website_photos", { featured: ["featured:2", "gallery:1"], gallery: ["gallery:3", "featured:1", "gallery:2"] });
  assert.deepEqual(tenant(db).featuredWorkImages, ["https://x.test/b.jpg", "https://x.test/c.jpg"]);
  assert.deepEqual(tenant(db).galleryImages, ["https://x.test/e.jpg", "https://x.test/a.jpg", "https://x.test/d.jpg"]);

  await approve("update_website_photos", { remove: ["gallery:3"] });
  assert.deepEqual(tenant(db).galleryImages, ["https://x.test/e.jpg", "https://x.test/a.jpg"]);
  assert.deepEqual(tenant(db).featuredWorkImages, ["https://x.test/b.jpg", "https://x.test/c.jpg"], "an untouched list stays");

  await approve("restore_website_version", {});
  assert.equal(tenant(db).galleryImages.length, 3);

  const bad = [
    [{ featured: ["featured:9"] }, /isn't a photo/],
    [{ featured: ["featured:1", "featured:1"] }, /twice/],
    [{ featured: ["featured:1"] }, /aren't in either list/],
    [{ featured: ["featured:2", "featured:1", "gallery:1"] }, /send the gallery list too/],
    [{}, /Give the new featured list/],
  ];
  for (const [args, re] of bad) {
    const r = await call("update_website_photos", args);
    assert.equal(r.isError, true, JSON.stringify(args));
    assert.match(String(r.body), re, JSON.stringify(args));
  }
});

/* ── Look of added sections: colors, label, icon, button ── */

test("a text section can get a background, text color, label, icon, and button, saved like the editors save them", async () => {
  const db = setup({ webSurfaceColors: { hero: "#111111" } });
  const args = {
    add: [{
      type: "text", title: "Holiday Sale", body: "$50 Blowout · $20 Haircut", kicker: "Christmas at the salon", icon: "gift",
      button: { label: "Book now", link: "book" }, background: "#7a1f2b", text_color: "#F3E3B0", accent_color: "#E7C873",
    }],
  };
  const first = await call("update_website_sections", args);
  assert.match(first.body.preview, /icon: gift, label "Christmas at the salon", button "Book now" → book, background #7A1F2B, text #F3E3B0, accent #E7C873/);
  const { result } = await approve("update_website_sections", args);
  assert.equal(result.isError, false, JSON.stringify(result.body));
  const t = tenant(db);
  const id = Object.keys(t.webBlocks)[0];
  assert.deepEqual(t.webBlocks[id], { type: "text", page: "home", icon: "gift", link: "book", accent: "#E7C873" });
  assert.equal(t.webCopyOverrides["wc.block." + id + ".kicker"], "Christmas at the salon");
  assert.equal(t.webCopyOverrides["wc.block." + id + ".cta"], "Book now");
  assert.equal(t.webSurfaceColors["block." + id], "#7A1F2B");
  assert.equal(t.webSurfaceColors.hero, "#111111", "other colors are kept");
  assert.equal(t.webTextColors["wc.block." + id + ".title"], "#F3E3B0");
  assert.equal(t.webTextColors["wc.block." + id + ".kicker"], "#F3E3B0");
  assert.equal(t.webButtonColors["wc.block." + id + ".cta"], "#E7C873");

  // Edit: change the button and drop the icon; removing the section cleans every trace.
  await approve("update_website_sections", { edit: [{ section: id, icon: "", button: { label: "See gift cards", link: "shop" } }] });
  assert.equal(tenant(db).webBlocks[id].icon, undefined);
  assert.equal(tenant(db).webBlocks[id].link, "shop");
  assert.equal(tenant(db).webCopyOverrides["wc.block." + id + ".cta"], "See gift cards");
  await approve("update_website_sections", { remove: [id] });
  const after = tenant(db);
  assert.ok(!after.webBlocks || !after.webBlocks[id]);
  assert.ok(!("block." + id in (after.webSurfaceColors || {})));
  assert.ok(!Object.keys(after.webTextColors || {}).some((k) => k.includes(id)));
  assert.ok(!Object.keys(after.webButtonColors || {}).some((k) => k.includes(id)));
  assert.equal(after.webSurfaceColors.hero, "#111111");
});

test("section looks refuse bad colors, icons, links, and options that don't fit the section", async () => {
  setup({ webBlocks: { "blk-f1": { type: "faq", page: "home", count: 2 } } });
  const bad = [
    [{ add: [{ type: "text", body: "x", background: "burgundy" }] }, /needs a color like #7A1F2B/],
    [{ add: [{ type: "text", body: "x", icon: "dragon" }] }, /Icons: tree/],
    [{ add: [{ type: "text", body: "x", button: { label: "Go", link: "javascript:alert(1)" } }] }, /needs a link/],
    [{ add: [{ type: "text", body: "x", button: { label: "Go", link: "not a link" } }] }, /needs a link/],
    [{ add: [{ type: "text", body: "x", button: { label: "x".repeat(40), link: "book" } }] }, /at most 30/],
    [{ add: [{ type: "text", body: "x", kicker: "x".repeat(70) }] }, /at most 60/],
    [{ edit: [{ section: "blk-f1", icon: "tree" }] }, /only for text and custom sections/],
    [{ edit: [{ section: "blk-f1", button: { label: "Go", link: "book" } }] }, /only for text and custom sections/],
  ];
  for (const [args, re] of bad) {
    const r = await call("update_website_sections", args);
    assert.equal(r.isError, true, JSON.stringify(args));
    assert.match(String(r.body), re, JSON.stringify(args));
  }
  const lowContrast = await call("update_website_sections", { add: [{ type: "text", body: "x", background: "#7A1F2B", text_color: "#5A1520" }] });
  assert.equal(lowContrast.isError, true);
  assert.match(String(lowContrast.body), /hard to read \(contrast/);
  // Colors work on any added section, including questions.
  const ok = await call("update_website_sections", { edit: [{ section: "blk-f1", background: "#112233", text_color: "#FFFFFF" }] });
  assert.equal(ok.isError, false, JSON.stringify(ok.body));
});

test("a background with no text color gets a readable text color picked for it", async () => {
  const db = setup();
  const dark = await approve("update_website_sections", { add: [{ type: "text", body: "Open late", background: "#7A1F2B" }] });
  assert.match(dark.preview, /text #FFFFFF \(picked to be readable\)/);
  const id = Object.keys(tenant(db).webBlocks)[0];
  assert.equal(tenant(db).webTextColors["wc.block." + id + ".title"], "#FFFFFF");
  const light = await approve("update_website_sections", { add: [{ type: "text", body: "Hello", background: "#F7F0E1" }] });
  assert.match(light.preview, /text #1A1A1A \(picked to be readable\)/);
});

test("gradients and fades save next to the section's color, pick readable text, and refuse unreadable ones", async () => {
  const db = setup();
  const grad = await approve("update_website_sections", { add: [{ type: "text", body: "Open late", gradient: { from: "#7A1F2B", to: "#2A0A10", direction: "down-right" } }] });
  assert.match(grad.preview, /gradient #7A1F2B to #2A0A10, down-right/);
  let t = tenant(db);
  const id = Object.keys(t.webBlocks)[0];
  assert.deepEqual(t.webSurfaceGradients["block." + id], { from: "#7A1F2B", to: "#2A0A10", dir: "down-right" });
  assert.equal(t.webSurfaceColors["block." + id], "#7A1F2B", "the from color is the plain color underneath");
  assert.equal(t.webTextColors["wc.block." + id + ".title"], "#FFFFFF", "text picked to be readable on both ends");

  // "glow" is accepted for a round gradient.
  await approve("update_website_sections", { edit: [{ section: id, gradient: { from: "#7A1F2B", to: "#2A0A10", direction: "glow" } }] });
  assert.equal(tenant(db).webSurfaceGradients["block." + id].dir, "radial");
  await approve("update_website_sections", { edit: [{ section: id, gradient: { from: "#7A1F2B", to: "#2A0A10", direction: "up-left" } }] });
  assert.equal(tenant(db).webSurfaceGradients["block." + id].dir, "up-left");
  await approve("update_website_sections", { edit: [{ section: id, gradient: { from: "#7A1F2B", to: "#2A0A10", direction: "diagonal" } }] });
  assert.equal(tenant(db).webSurfaceGradients["block." + id].dir, "down-right", "the old word diagonal still works");
  // A fade ends in transparent, and a plain background afterwards removes the gradient.
  await approve("update_website_sections", { edit: [{ section: id, gradient: { from: "#F7F0E1", fade: true, direction: "up" } }] });
  assert.deepEqual(tenant(db).webSurfaceGradients["block." + id], { from: "#F7F0E1", to: "transparent", dir: "up" });
  assert.equal(tenant(db).webTextColors["wc.block." + id + ".body"], "#1A1A1A");
  await approve("update_website_sections", { edit: [{ section: id, background: "#112233" }] });
  assert.ok(!("block." + id in tenant(db).webSurfaceGradients));

  // Bad input, and a text color that can't be read on one end of a gradient.
  const bad = [
    [{ add: [{ type: "text", body: "x", gradient: { from: "red", to: "#111111" } }] }, /from color/],
    [{ add: [{ type: "text", body: "x", gradient: { from: "#111111" } }] }, /to color/],
    [{ add: [{ type: "text", body: "x", gradient: { from: "#111111", to: "#222222", direction: "sideways" } }] }, /direction is one of/],
    [{ add: [{ type: "text", body: "x", gradient: { from: "#7A1F2B", to: "#F7F0E1" }, text_color: "#FFFFFF" }] }, /hard to read/],
  ];
  for (const [args, re] of bad) {
    const r = await call("update_website_sections", args);
    assert.equal(r.isError, true, JSON.stringify(args));
    assert.match(String(r.body), re, JSON.stringify(args));
  }

  // Removing the section clears its gradient.
  await approve("update_website_sections", { remove: [id] });
  assert.ok(!("block." + id in (tenant(db).webSurfaceGradients || {})));
});


test("a custom section saves its layout, pieces, icons and style, and undo restores everything", async () => {
  const db = setup({});
  const before = {};
  for (const k of CATALOG.historyKeys) before[k] = JSON.parse(JSON.stringify(tenant(db)[k] === undefined ? null : tenant(db)[k]));
  const { result } = await approve("update_website_sections", {
    add: [
      { type: "custom", layout: "banner", kicker: "Holiday offer", title: "Give the gift of a fresh look", body: "Gift cards for any service.", icon: "gift", button: { label: "Book now", link: "book" }, accent_color: "#C8A24A", corners: "round", spacing: "roomy" },
      { type: "custom", layout: "cards", columns: 3, title: "Why us", pieces: [{ title: "Cuts", text: "Classic.", icon: "scissors" }, { title: "Color", text: "Full color.", icon: "sparkle" }, { title: "Beard", text: "Shape.", icon: "" }], align: "left" },
      { type: "custom", layout: "steps", title: "How it works", pieces: [{ title: "Pick", text: "A service." }, { title: "Choose", text: "A time." }] },
    ],
  });
  assert.equal(result.isError, false, JSON.stringify(result.body));
  const t = tenant(db);
  const ids = Object.keys(t.webBlocks);
  const banner = ids.find((id) => t.webBlocks[id].layout === "banner");
  const cards = ids.find((id) => t.webBlocks[id].layout === "cards");
  const steps = ids.find((id) => t.webBlocks[id].layout === "steps");
  assert.equal(t.webBlocks[banner].type, "custom");
  assert.equal(t.webBlocks[banner].radius, "round");
  assert.equal(t.webBlocks[banner].space, "roomy");
  assert.equal(t.webBlocks[banner].icon, "gift");
  assert.equal(t.webBlocks[banner].link, "book");
  assert.equal(t.webBlocks[banner].accent, "#C8A24A");
  assert.equal(t.webCopyOverrides["wc.block." + banner + ".kicker"], "Holiday offer");
  assert.equal(t.webBlocks[cards].count, 3);
  assert.equal(t.webBlocks[cards].cols, 3);
  assert.equal(t.webBlocks[cards].align, "left");
  assert.deepEqual(t.webBlocks[cards].itemIcons, ["scissors", "sparkle", ""]);
  assert.equal(t.webCopyOverrides["wc.block." + cards + ".t2"], "Color");
  assert.equal(t.webCopyOverrides["wc.block." + cards + ".b3"], "Shape.");
  assert.equal(t.webBlocks[steps].count, 2);
  assert.ok(t.webPage.home.order.includes(banner) && t.webPage.home.order.includes(cards) && t.webPage.home.order.includes(steps));

  // Editing the pieces replaces them and drops the words of pieces that are gone.
  await approve("update_website_sections", { edit: [{ section: cards, pieces: [{ title: "Only one", text: "Yes.", icon: "star" }], columns: 2, corners: "square" }] });
  const t2 = tenant(db);
  assert.equal(t2.webBlocks[cards].count, 1);
  assert.equal(t2.webBlocks[cards].cols, 2);
  assert.equal(t2.webBlocks[cards].radius, "square");
  assert.deepEqual(t2.webBlocks[cards].itemIcons, ["star"]);
  assert.ok(!("wc.block." + cards + ".t2" in t2.webCopyOverrides) && !("wc.block." + cards + ".b3" in t2.webCopyOverrides));

  // The design read tells ChatGPT the layout and carries the guide.
  const design = await call("get_website_design");
  assert.equal(design.body.added_sections.find((x) => x.section === cards).layout, "cards");
  assert.ok(design.body.custom_section_guide.layouts.cards);
  assert.ok(design.body.custom_section_guide.icons.includes("calendar"));

  await approve("update_website_sections", { remove: [banner, cards, steps] });
  const t3 = tenant(db);
  assert.ok(!Object.keys(t3.webCopyOverrides).some((k) => k.startsWith("wc.block." + cards + ".")));
});

test("custom sections refuse bad input and warn when they copy a built-in section", async () => {
  setup({});
  const bad = [
    [{ add: [{ type: "custom", layout: "carousel", title: "x" }] }, /Layouts: column, banner, cards, steps/],
    [{ add: [{ type: "custom", layout: "cards", title: "x" }] }, /needs pieces/],
    [{ add: [{ type: "custom", layout: "steps", title: "x" }] }, /needs pieces/],
    [{ add: [{ type: "custom", layout: "banner" }] }, /needs a title or body/],
    [{ add: [{ type: "custom", layout: "banner", title: "x", pieces: [{ title: "a" }] }] }, /Pieces are for the cards and steps/],
    [{ add: [{ type: "custom", layout: "cards", pieces: [] }] }, /1 to 12 pieces/],
    [{ add: [{ type: "custom", layout: "cards", pieces: Array.from({ length: 13 }, () => ({ title: "a" })) }] }, /1 to 12 pieces/],
    [{ add: [{ type: "custom", layout: "cards", columns: 5, pieces: [{ title: "a" }] }] }, /2, 3, or 4/],
    [{ add: [{ type: "custom", layout: "cards", pieces: [{ title: "a", icon: "dragon" }] }] }, /Icons:/],
    [{ add: [{ type: "custom", layout: "cards", pieces: [{ title: "x".repeat(90) }] }] }, /at most 80/],
    [{ add: [{ type: "custom", title: "x", corners: "pointy" }] }, /square, soft, or round/],
    [{ add: [{ type: "custom", title: "x", spacing: "huge" }] }, /tight, normal, or roomy/],
    [{ add: [{ type: "custom", title: "x", align: "right" }] }, /left or center/],
    [{ add: [{ type: "text", body: "x", layout: "cards" }] }, /only for custom sections/],
  ];
  for (const [args, re] of bad) {
    const r = await call("update_website_sections", args);
    assert.equal(r.isError, true, JSON.stringify(args));
    assert.match(String(r.body), re, JSON.stringify(args));
  }
  const dup = await call("update_website_sections", { add: [{ type: "custom", layout: "column", title: "Price list", body: "Cuts $30" }] });
  assert.equal(dup.isError, false, JSON.stringify(dup.body));
  assert.match(JSON.stringify(dup.body), /built-in services section/);
});
