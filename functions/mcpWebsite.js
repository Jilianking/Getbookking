/**
 * Website editing for the AI assistant (ChatGPT, Claude) — part A: reading the design, text, style
 * (template, palette, colors), saved versions, and undo.
 *
 * Changes save the same fields the website editor saves (functions/websiteCatalog.json lists them), so the
 * live site, the web editor, and the iPhone editor all see them. The tenant write is copied to
 * publicSites by publicSite.js, which is what the live site reads.
 *
 * Every change goes through mcp.js's two-step approval (preview, then confirm_code). Before a change is
 * written, the fields it could touch are saved in tenants/{id}/siteVersions so it can be undone.
 *
 * Off unless MCP_WEBSITE_EDIT is "all" or lists the shop's tenant id (comma-separated).
 */
"use strict";

const admin = require("firebase-admin");
const CATALOG = require("./websiteCatalog.json");

const VERSIONS = "siteVersions";
const KEEP_VERSIONS = 30;
const MAX_TEXT_CHANGES = 40;
const NAME_SOFT_LIMIT = 35;

const READ_TOOLS = new Set(["get_website_design", "list_website_versions"]);
const ACTION_TOOLS = new Set(["update_website_text", "update_website_style", "restore_website_version"]);

/* ── Who has it ── */

/** setting: "off", "all", or a comma-separated list of tenant ids and/or owner emails. */
function enabledFor(setting, tenantId, email) {
  const v = String(setting || "").trim().toLowerCase();
  if (!v || v === "off" || v === "false") return false;
  if (v === "all" || v === "true") return true;
  const list = v.split(",").map((s) => s.trim()).filter(Boolean);
  if (list.includes(String(tenantId || "").toLowerCase())) return true;
  const e = String(email || "").trim().toLowerCase();
  return !!e && list.includes(e);
}

/** Whether the setting names anyone by email (so the caller knows to look the email up). */
function listsEmails(setting) {
  return String(setting || "").includes("@");
}

/* ── Templates ── */

const THEME_FAMILY = {
  "luxe-v1": "luxe",
  "blade-v1": "blade",
  "stonecut-v1": "stonecut",
  "studio-12-v1": "studio12",
  "charter-v1": "charter",
};

function familyOf(tenant) {
  return THEME_FAMILY[String((tenant && tenant.webThemeId) || "")] || "classic";
}

/** Same rule as the web editor: charter shops only get the Charter template, everyone else never does. */
function isCharterShop(t) {
  const plan = String(t.subscriptionPlan || "").toLowerCase();
  if (plan === "charter" || plan === "charters") return true;
  if (String(t.webThemeId || "").toLowerCase() === "charter-v1") return true;
  return String(t.industry || "").toLowerCase() === "charters";
}

function templateChoices(t) {
  const charter = isCharterShop(t);
  return CATALOG.templates.filter((x) => (charter ? x.charterOnly : !x.charterOnly));
}

/** Classic has a different id per business type (same as the web editor). */
function classicThemeId(industry) {
  switch (String(industry || "")) {
    case "hair": return "hair-salon-v1";
    case "barber": return "barber-shop-v1";
    case "tattoos": return "tattoo-studio-v1";
    case "nails": return "nail-salon-v1";
    default: return "custom-standard";
  }
}

function templateName(family) {
  const t = CATALOG.templates.find((x) => x.family === family);
  return t ? t.name : family;
}

/* ── Colors ── */

const COLOR_FIELDS = {
  backgroundColor: "Page background",
  cardSurfaceColor: "Cards",
  textColor: "Text",
  primaryColor: "Buttons and accents",
  primaryColorHover: "Buttons when pressed",
  accentTextColor: "Accent text",
  featuredWorkBackgroundColor: "Featured work background",
  featuredWorkTextColor: "Featured work text",
  galleryPageBackgroundColor: "Gallery background",
  galleryPageTextColor: "Gallery text",
  aboutSectionBackgroundColor: "About background",
  aboutSectionTextColor: "About text",
  bookingFormCardBackgroundColor: "Booking form card",
};

/** Charter uses Classic's colors and palettes, the same as the editor. */
function colorFamily(family) {
  return family === "charter" ? "classic" : family;
}

function paletteSet(family) {
  const all = CATALOG.palettes.families;
  return all[colorFamily(family)] || all.classic;
}

/** The fields a template starts with when you switch to it (web editor's defaultColorUpdates). */
function templateColorUpdates(family) {
  const p = CATALOG.templateColors[colorFamily(family)] || CATALOG.templateColors.classic;
  const c = p.c;
  return {
    webColorPaletteId: p.id,
    backgroundColor: c[0],
    cardSurfaceColor: c[1],
    textColor: c[2],
    primaryColor: c[3],
    primaryColorHover: c[4],
    accentTextColor: c[3],
    featuredWorkBackgroundColor: c[5],
    featuredWorkTextColor: c[6],
    bookingFormCardBackgroundColor: c[7],
    galleryPageBackgroundColor: c[5],
    galleryPageTextColor: c[6],
    aboutSectionBackgroundColor: c[8],
    aboutSectionTextColor: c[9],
    webTextColors: {},
    webButtonColors: {},
    webSurfaceColors: {},
    webTextFontSizes: {},
    sidebarBackgroundColor: c[3],
    sidebarTextColor: "",
    sidebarCloseIconColor: "",
    sidebarIconColorHome: "",
    sidebarIconColorBooking: "",
  };
}

/** A palette, the same as choosing it in the editor: its colors, with one-off spot colors cleared. */
function paletteUpdates(paletteId, tokens) {
  return Object.assign({ webColorPaletteId: paletteId }, tokens, {
    webTextColors: {},
    webButtonColors: {},
    webSurfaceColors: {},
    webTextFontSizes: {},
    sidebarBackgroundColor: tokens.primaryColor,
    sidebarTextColor: "",
    sidebarCloseIconColor: "",
    sidebarIconColorHome: "",
    sidebarIconColorBooking: "",
  });
}

function paletteTokens(p) {
  const out = {};
  CATALOG.palettes.keys.forEach((k, i) => { out[k] = p[4][i]; });
  return out;
}

function findByIdOrName(list, wanted, idAt, nameAt) {
  const w = String(wanted || "").trim().toLowerCase();
  if (!w) return null;
  return list.find((x) => String(x[idAt]).toLowerCase() === w) ||
    list.find((x) => String(x[nameAt]).toLowerCase() === w) || null;
}

function hex(v) {
  const s = String(v || "").trim();
  return /^#[0-9a-fA-F]{6}$/.test(s) ? s.toUpperCase() : "";
}

/* ── Website text ── */

const PREFIX_FAMILY = { classic: "classic", luxe: "luxe", blade: "blade", stonecut: "stonecut", s12: "studio12", charter: "charter" };
const SHARED_PREFIXES = new Set(["generic", "footer", "book", "site", "contact"]);
const FIELD_FAMILY = [["classic", "classic"], ["luxe", "luxe"], ["blade", "blade"], ["studio12", "studio12"]];

/** Spots filled from business info (phone, tagline, about...). Those change through the field itself. */
const INFO_SPOTS = new Set(Object.values(CATALOG.businessInfoSpots).flat());

/** Extra text kept on the shop record itself. */
const EXTRA_FIELDS = {
  seoTitle: "Google title",
  seoDescription: "Google description",
  siteAnnouncementText: "Announcement bar",
};

const FRIENDLY = {
  "wc.site.displayName": "Website name: the business's name in the header, footer, and browser tab (not for slogans)",
  tagline: "Tagline",
  aboutText: "About",
  contactPhone: "Phone",
  contactEmail: "Email",
  contactAddress: "Street address",
  contactAddressSuite: "Suite or unit",
  serviceArea: "City or service area",
};

function isHeadline(spot) {
  return /^wc\.[a-z0-9]+\.heroTitle$/.test(spot);
}

function spotLabel(spot) {
  if (isHeadline(spot)) return "Headline: the big words at the top of the homepage (shows the website name until it's changed)";
  return FRIENDLY[spot] || EXTRA_FIELDS[spot] || CATALOG.fieldLabels[spot] || spot;
}

/** The name the site shows: the website name if one was set, else the shop's own name. */
function siteName(t) {
  const m = t.webCopyOverrides || {};
  return String(m["wc.site.displayName"] || t.displayName || t.businessName || "").trim();
}

function fieldFamily(field) {
  const hit = FIELD_FAMILY.find(([prefix]) => field.startsWith(prefix));
  return hit ? hit[1] : null;
}

/** Every text spot this shop's template shows, in a stable order. */
function textSpotsFor(family) {
  const fields = CATALOG.siteTextFields.filter((f) => {
    const fam = fieldFamily(f);
    return !fam || fam === family;
  });
  const keys = Object.keys(CATALOG.textSpots).filter((k) => {
    if (INFO_SPOTS.has(k)) return false;
    const prefix = k.split(".")[1];
    return SHARED_PREFIXES.has(prefix) || PREFIX_FAMILY[prefix] === family;
  });
  return { fields: fields.concat(Object.keys(EXTRA_FIELDS)), keys };
}

function maxLength(spot) {
  if (spot === "seoTitle") return 120;
  if (spot === "seoDescription") return 300;
  if (spot === "siteAnnouncementText") return 200;
  if (/about|bio|body|description|lead|sub$/i.test(spot)) return 3000;
  return 300;
}

/** Plain text only: no tags, no control characters. */
function cleanText(v) {
  return String(v == null ? "" : v)
    .replace(/\r\n?/g, "\n")
    .replace(/<[^>]*>/g, "")
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, "")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

function currentText(t, spot) {
  if (spot.startsWith("wc.")) {
    const m = t.webCopyOverrides || {};
    if (Object.prototype.hasOwnProperty.call(m, spot) && (!isHeadline(spot) || String(m[spot] || "").trim())) {
      return String(m[spot] == null ? "" : m[spot]);
    }
    if (isHeadline(spot)) return siteName(t);
    const d = CATALOG.textSpots[spot] && CATALOG.textSpots[spot].default;
    return d == null ? null : d;
  }
  return t[spot] == null ? "" : String(t[spot]);
}

function short(s, n) {
  const v = String(s == null ? "" : s).replace(/\s+/g, " ").trim();
  return v.length > (n || 90) ? v.slice(0, (n || 90) - 1) + "…" : v;
}

/* ── Read tools ── */

function websiteUrl(t) {
  const slug = String(t.slug || "");
  if (t.customDomainStatus === "active" && t.customDomain) return "https://www." + String(t.customDomain).replace(/^www\./, "");
  return slug ? `https://${slug}.getbookking.com` : "";
}

function textResult(obj) {
  return { content: [{ type: "text", text: typeof obj === "string" ? obj : JSON.stringify(obj, null, 2) }] };
}

async function getWebsiteDesign(ctx) {
  const t = ctx.tenant;
  const family = familyOf(t);
  const palettes = paletteSet(family);
  const spots = textSpotsFor(family);
  const text = [];
  for (const f of spots.fields) {
    text.push({ spot: f, label: spotLabel(f), now: short(currentText(t, f), 400) });
  }
  for (const k of spots.keys) {
    const now = currentText(t, k);
    const custom = Object.prototype.hasOwnProperty.call(t.webCopyOverrides || {}, k);
    text.push({
      spot: k,
      label: spotLabel(k),
      now: now == null ? "(filled in from the shop's info)" : short(now, 400),
      ...(custom ? { changed: true } : {}),
    });
  }
  const spotColors = ["webSurfaceColors", "webTextColors", "webButtonColors"]
    .reduce((n, k) => n + Object.keys(t[k] || {}).length, 0);
  return textResult({
    website: websiteUrl(t),
    template: {
      now: templateName(family),
      choices: templateChoices(t).map((x) => ({ template: x.family, name: x.name, look: x.about })),
    },
    colors: {
      palette: String(t.webColorPaletteId || "original"),
      now: Object.keys(COLOR_FIELDS).reduce((o, k) => ((o[k] = { label: COLOR_FIELDS[k], value: t[k] || "" }), o), {}),
      spotColorsSetInEditor: spotColors,
      paletteChoices: palettes.palettes.map((p) => ({ palette: p[0], name: p[1], tone: p[2] || "" })),
      ...(palettes.accents && palettes.accents.length
        ? { accentChoices: palettes.accents.map((a) => ({ accent: a[0], name: a[1] })) }
        : {}),
    },
    text,
    announcement: { on: !!t.siteAnnouncementEnabled, text: String(t.siteAnnouncementText || "") },
    notes: [
      "Change text with update_website_text, using the spot ids above. use_default puts a spot back to the template's own wording.",
      "The website name (wc.site.displayName) is the business's name. For a slogan or a new headline, use the headline spot (wc.<template>.heroTitle) or the tagline instead, and only change the name if the owner asks to rename the business.",
      "Change the template, palette, accent, or single colors with update_website_style. A new template starts on its own colors.",
      "Every change shows the owner a preview first and can be undone with restore_website_version.",
      "Photos, section order, and layouts can't be changed from here yet; the owner can do that in the Get Bookking app.",
    ],
  });
}

function whenLabel(d, tz) {
  try {
    return d.toLocaleString("en-US", { timeZone: tz, weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
  } catch (e) {
    return d.toISOString();
  }
}

function toDate(v) {
  if (!v) return null;
  if (typeof v.toDate === "function") return v.toDate();
  if (v instanceof Date) return v;
  const d = new Date(v);
  return isNaN(d.getTime()) ? null : d;
}

async function listWebsiteVersions(ctx) {
  const tz = String(ctx.tenant.timeZone || "America/New_York");
  const snap = await ctx.tenantRef.collection(VERSIONS).orderBy("createdAt", "desc").limit(15).get();
  const versions = snap.docs.map((d) => {
    const v = d.data() || {};
    const at = toDate(v.createdAt);
    return { version_id: d.id, saved: at ? whenLabel(at, tz) : "", before: String(v.summary || "") };
  });
  return textResult({
    count: versions.length,
    versions,
    note: versions.length
      ? "Each version is the website as it was just before that change. restore_website_version puts one back."
      : "No saved versions yet. One is saved before every change made here.",
  });
}

/* ── Planning changes (preview first) ── */

function planText(t, args) {
  const changes = Array.isArray(args.changes) ? args.changes : [];
  if (!changes.length) return { error: "Say which text to change: changes is a list of { spot, text }." };
  if (changes.length > MAX_TEXT_CHANGES) return { error: "Too many changes at once (" + MAX_TEXT_CHANGES + " max). Split them up." };
  const family = familyOf(t);
  const spots = textSpotsFor(family);
  const allowedFields = new Set(spots.fields);
  const allowedKeys = new Set(spots.keys);
  const set = {};
  const copySet = {};
  const copyRemove = [];
  const lines = [];
  for (const c of changes) {
    const spot = String((c && c.spot) || "").trim();
    if (!allowedFields.has(spot) && !allowedKeys.has(spot)) {
      return { error: "\"" + spot + "\" isn't a text spot on this shop's " + templateName(family) + " template. Use the spot ids from get_website_design." };
    }
    const label = spotLabel(spot);
    const before = currentText(t, spot);
    if (c.use_default) {
      if (!spot.startsWith("wc.")) return { error: label + " has no template default. Give the new text instead." };
      copyRemove.push(spot);
      const d = CATALOG.textSpots[spot].default;
      lines.push(label + ": back to the template's wording" + (d ? " (\"" + short(d) + "\")" : ""));
      continue;
    }
    const text = cleanText(c.text);
    const max = maxLength(spot);
    if (text.length > max) return { error: label + " can be at most " + max + " characters (this one is " + text.length + ")." };
    if (spot.startsWith("wc.")) copySet[spot] = text;
    else set[spot] = text;
    if (spot === "siteAnnouncementText") set.siteAnnouncementEnabled = !!text;
    lines.push(label + ": \"" + short(before == null ? "(from the shop's info)" : before) + "\" → " + (text ? "\"" + short(text) + "\"" : "(blank)") +
      (spot === "wc.site.displayName" && text.length > NAME_SOFT_LIMIT
        ? " (note: names over " + NAME_SOFT_LIMIT + " characters get shortened with … in the header on phones)"
        : ""));
  }
  return {
    run: { kind: "website", summary: "Text: " + lines.length + " change" + (lines.length === 1 ? "" : "s"), set, copySet, copyRemove },
    preview: "Change the website text:\n- " + lines.join("\n- "),
  };
}

function planStyle(t, args) {
  let family = familyOf(t);
  const updates = {};
  const lines = [];
  const current = (k) => (Object.prototype.hasOwnProperty.call(updates, k) ? updates[k] : t[k]);

  if (args.template) {
    const want = String(args.template).trim().toLowerCase().replace(/\s+/g, "");
    const choice = templateChoices(t).find((x) => x.family === want || x.name.toLowerCase().replace(/\s+/g, "") === want);
    if (!choice) {
      return { error: "Templates this shop can use: " + templateChoices(t).map((x) => x.family).join(", ") + "." };
    }
    if (choice.family !== family) {
      const themeId = choice.id || classicThemeId(t.industry);
      Object.assign(updates, { webThemeId: themeId, resolvedWebThemeId: themeId, webSectionLayouts: {} }, templateColorUpdates(choice.family));
      lines.push("Template: " + templateName(family) + " → " + choice.name + " (starts on " + choice.name + "'s own colors and layouts)");
      family = choice.family;
    }
  }

  const set = paletteSet(family);
  if (args.palette) {
    const p = findByIdOrName(set.palettes, args.palette, 0, 1);
    if (!p) return { error: "That palette isn't one of this template's. Use a palette id from get_website_design." };
    Object.assign(updates, paletteUpdates(p[0], paletteTokens(p)));
    lines.push("Color palette: " + p[1] + (p[2] ? " (" + p[2] + ")" : ""));
  }

  if (args.accent) {
    const accents = set.accents || [];
    if (!accents.length) return { error: templateName(family) + " has no accent choices. Pick a palette or set primaryColor instead." };
    const a = findByIdOrName(accents, args.accent, 0, 1);
    if (!a) return { error: "Accents for " + templateName(family) + ": " + accents.map((x) => x[0]).join(", ") + "." };
    // Same as the editor's accent chips: keep the palette, swap the accent.
    const tok = {};
    CATALOG.palettes.keys.forEach((k) => { tok[k] = current(k) || ""; });
    tok.primaryColor = a[2];
    tok.primaryColorHover = a[3];
    tok.accentTextColor = a[2];
    Object.assign(updates, paletteUpdates(String(current("webColorPaletteId") || "original"), tok));
    lines.push("Accent color: " + a[1] + " (" + a[2] + ")");
  }

  const colors = args.colors && typeof args.colors === "object" ? args.colors : {};
  for (const [field, raw] of Object.entries(colors)) {
    if (!COLOR_FIELDS[field]) return { error: "\"" + field + "\" isn't a color setting. Use: " + Object.keys(COLOR_FIELDS).join(", ") + "." };
    const value = hex(raw);
    if (!value) return { error: COLOR_FIELDS[field] + " needs a color like #1A1410." };
    lines.push(COLOR_FIELDS[field] + ": " + (current(field) || "none") + " → " + value);
    updates[field] = value;
    if (field === "primaryColor" && !colors.sidebarBackgroundColor) updates.sidebarBackgroundColor = value;
  }

  if (!lines.length) return { error: "Nothing to change. Give a template, palette, accent, or colors." };
  return {
    run: { kind: "website", summary: "Style: " + lines.map((l) => l.split(":")[0]).join(", "), set: updates },
    preview: "Change the website's look:\n- " + lines.join("\n- "),
  };
}

async function planRestore(ctx, args) {
  const col = ctx.tenantRef.collection(VERSIONS);
  let snap;
  const id = String(args.version_id || "").trim();
  if (id) {
    snap = await col.doc(id).get();
    if (!snap.exists) return { error: "That version wasn't found. Use list_website_versions." };
  } else {
    const latest = await col.orderBy("createdAt", "desc").limit(1).get();
    if (latest.empty) return { error: "There's nothing to undo yet." };
    snap = latest.docs[0];
  }
  const v = snap.data() || {};
  const at = toDate(v.createdAt);
  const when = at ? whenLabel(at, String(ctx.tenant.timeZone || "America/New_York")) : "";
  return {
    run: { kind: "restore", versionId: snap.id, summary: "Undo: " + String(v.summary || "an earlier change") },
    preview: "Put the website back to how it was before \"" + String(v.summary || "an earlier change") + "\"" + (when ? " (" + when + ")" : "") + ". This can be undone too.",
  };
}

async function plan(ctx, name, args) {
  if (name === "update_website_text") return planText(ctx.tenant, args);
  if (name === "update_website_style") return planStyle(ctx.tenant, args);
  if (name === "restore_website_version") return planRestore(ctx, args);
  return { error: "Unknown website tool." };
}

/* ── Saving (after the owner says yes) ── */

function snapshot(t) {
  const before = {};
  const missing = [];
  for (const k of CATALOG.historyKeys) {
    if (Object.prototype.hasOwnProperty.call(t, k) && t[k] !== undefined) before[k] = t[k];
    else missing.push(k);
  }
  return { before, missing };
}

async function run(ctx, runPlan) {
  const fs = ctx.db;
  const FieldValue = admin.firestore.FieldValue;
  const versionRef = ctx.tenantRef.collection(VERSIONS).doc();
  await fs.runTransaction(async (tx) => {
    const snap = await tx.get(ctx.tenantRef);
    const t = snap.data() || {};
    let writes;
    if (runPlan.kind === "restore") {
      const vSnap = await tx.get(ctx.tenantRef.collection(VERSIONS).doc(runPlan.versionId));
      if (!vSnap.exists) throw new Error("That version is gone.");
      const v = vSnap.data() || {};
      writes = {};
      for (const k of CATALOG.historyKeys) {
        if (Object.prototype.hasOwnProperty.call(v.before || {}, k)) writes[k] = v.before[k];
        else if (Object.prototype.hasOwnProperty.call(t, k)) writes[k] = FieldValue.delete();
      }
    } else {
      writes = Object.assign({}, runPlan.set || {});
      const copySet = runPlan.copySet || {};
      const copyRemove = runPlan.copyRemove || [];
      if (Object.keys(copySet).length || copyRemove.length) {
        // Merge into the copy that's saved now, so edits made in the meantime are kept.
        const map = Object.assign({}, t.webCopyOverrides || {});
        Object.assign(map, copySet);
        copyRemove.forEach((k) => { delete map[k]; });
        writes.webCopyOverrides = map;
      }
    }
    const { before, missing } = snapshot(t);
    tx.set(versionRef, {
      createdAt: FieldValue.serverTimestamp(),
      by: "ai-assistant",
      byUid: ctx.uid,
      summary: String(runPlan.summary || "Website change").slice(0, 200),
      changed: Object.keys(writes),
      before,
      missing,
    });
    tx.update(ctx.tenantRef, writes);
  });
  await pruneVersions(ctx).catch((e) => console.warn("siteVersions prune", e.message || e));
  const url = websiteUrl(ctx.tenant);
  return (runPlan.kind === "restore" ? "Done. The website is back to how it was." : "Done. The website is updated.") +
    (url ? " See it at " + url + " (it can take a few seconds to show)." : "") +
    " To undo, use restore_website_version.";
}

async function pruneVersions(ctx) {
  const snap = await ctx.tenantRef.collection(VERSIONS).orderBy("createdAt", "desc").offset(KEEP_VERSIONS).limit(50).get();
  await Promise.all(snap.docs.map((d) => d.ref.delete()));
}

/* ── Tool list ── */

const APPROVAL =
  " Two steps: call without confirm_code to get a preview, show it to the owner, and only after the owner clearly says yes " +
  "call again with the same arguments plus the confirm_code.";

const TOOLS = [
  {
    name: "get_website_design",
    title: "Website design",
    description:
      "Everything that can be changed on the shop's website from here: the template and the other templates the shop can switch to, " +
      "the color palette and colors (with the palettes and accents to choose from), and every text spot with its current wording. " +
      "Call this before suggesting or making website changes.",
    inputSchema: { type: "object", properties: {} },
    annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
  },
  {
    name: "list_website_versions",
    title: "Website versions",
    description: "The website's saved versions, newest first. One is saved automatically before every change made here.",
    inputSchema: { type: "object", properties: {} },
    annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
  },
  {
    name: "update_website_text",
    title: "Change website text",
    description:
      "Change words on the shop's website: headlines, the tagline, about text, section titles, button words, contact details, " +
      "the announcement bar, and the Google title and description. Use spot ids from get_website_design. Plain text only. " +
      "Write in the owner's voice and keep it specific to their business; avoid stock marketing phrases. " +
      "wc.site.displayName is the business's name (header, footer, browser tab); put slogans in the headline spot or the tagline, " +
      "and change the name only when the owner asks to rename the business." + APPROVAL,
    inputSchema: {
      type: "object",
      properties: {
        changes: {
          type: "array",
          description: "Up to " + MAX_TEXT_CHANGES + " changes.",
          items: {
            type: "object",
            properties: {
              spot: { type: "string", description: "A spot id from get_website_design, e.g. aboutText or wc.luxe.heroCta." },
              text: { type: "string", description: "The new wording. Empty leaves the spot blank." },
              use_default: { type: "boolean", description: "Put this spot back to the template's own wording instead." },
            },
            required: ["spot"],
          },
        },
        confirm_code: { type: "string", description: "Only after the owner approves the preview." },
      },
      required: ["changes"],
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true },
  },
  {
    name: "update_website_style",
    title: "Change website look",
    description:
      "Change how the shop's website looks: switch template, pick a color palette, swap the accent color (templates that have accents), " +
      "or set single colors. Choices come from get_website_design. Switching template puts it on that template's own colors unless a palette " +
      "or colors are given in the same call. Picking a palette clears one-off colors set in the editor." + APPROVAL,
    inputSchema: {
      type: "object",
      properties: {
        template: { type: "string", description: "A template from get_website_design, e.g. luxe, blade, stonecut, studio12, classic." },
        palette: { type: "string", description: "A palette id or name from get_website_design (for the template it will be on)." },
        accent: { type: "string", description: "An accent id or name, for templates that have accent choices." },
        colors: {
          type: "object",
          description: "Single colors as #RRGGBB, keyed by: " + Object.keys(COLOR_FIELDS).join(", ") + ".",
          additionalProperties: { type: "string" },
        },
        confirm_code: { type: "string", description: "Only after the owner approves the preview." },
      },
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true },
  },
  {
    name: "restore_website_version",
    title: "Undo website change",
    description:
      "Put the website back to a saved version. With no version_id it undoes the most recent change made here. " +
      "The current website is saved first, so a restore can be undone too." + APPROVAL,
    inputSchema: {
      type: "object",
      properties: {
        version_id: { type: "string", description: "From list_website_versions. Leave out to undo the last change." },
        confirm_code: { type: "string", description: "Only after the owner approves the preview." },
      },
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true },
  },
];

const HANDLERS = {
  get_website_design: getWebsiteDesign,
  list_website_versions: listWebsiteVersions,
};

module.exports = {
  TOOLS,
  READ_TOOLS,
  ACTION_TOOLS,
  HANDLERS,
  enabledFor,
  listsEmails,
  plan,
  run,
  _test: { familyOf, textSpotsFor, planText, planStyle, templateColorUpdates, cleanText, CATALOG },
};
