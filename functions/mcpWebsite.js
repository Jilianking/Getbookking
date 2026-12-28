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
const ACTION_TOOLS = new Set(["update_website_text", "update_website_style", "update_website_layout", "update_website_sections", "update_website_products", "update_website_photos", "restore_website_version"]);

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


/* ── Layouts, sections, header, buttons, footer ── */

const LOOKS = ["solid", "outline", "pill", "link"];
const BRANDS = ["name", "logo", "both"];
const SIDES = ["left", "center", "right"];
const FOOTER_BLOCKS = {
  show_name: ["showName", "Shop name"],
  show_nav: ["showNav", "Page links"],
  show_social: ["showSocial", "Social icons"],
  show_contact: ["showContact", "Contact details"],
  show_hours: ["showHours", "Hours"],
  show_book: ["showBook", "Book button"],
};
const FOOTER_BLOCK_DEFAULTS = { showName: true, showNav: true, showSocial: true, showContact: true, showHours: false, showBook: true };
const FOOTER_MAX_LINKS = 6;
const SLOT_LABELS = {
  header: "Header", hero: "Hero", gallery: "Gallery", services: "Services", shop: "Shop",
  about: "About", team: "Team", promo: "Promo", footer: "Footer",
};
// The section a layout slot belongs to on the home page (header, hero and footer are always there).
const SLOT_SECTIONS = {
  gallery: ["featured", "gallery"], services: ["services"], shop: ["shop"], about: ["about"], team: ["team"], promo: ["promo"],
};
const BUTTON_PREFIX = { classic: "wc.classic.", luxe: "wc.luxe.", blade: "wc.blade.", stonecut: "wc.stonecut.", studio12: "wc.s12." };
const SHARED_BUTTON_PREFIXES = ["wc.book.", "wc.footer."];

function plainObject(v) {
  return v && typeof v === "object" && !Array.isArray(v) ? v : {};
}

/** The home-page sections the template has, as the editor lists them. */
function templateSections(family) {
  return CATALOG.homeSections[family] || [];
}

/** Sections the owner added (text box, FAQ, policies, hours) on the home page. */
function addedSections(t) {
  return Object.keys(plainObject(t.webBlocks))
    .filter((id) => {
      const b = plainObject(t.webBlocks[id]);
      return b.type !== "inline" && String(b.page || "home") === "home";
    })
    .map((id) => ({ id, label: addedLabel(plainObject(t.webBlocks[id]).type), added: true }));
}

function addedLabel(type) {
  return ({ text: "Text box", custom: "Custom section", faq: "Questions", policies: "Policies", hours: "Hours and map" })[type] || "Added section";
}

/** The saved order, with sections the order doesn't mention placed after their usual neighbor (same as the site). */
function orderedSections(t, family) {
  const list = templateSections(family).concat(addedSections(t));
  const saved = plainObject(plainObject(t.webPage).home);
  const order = Array.isArray(saved.order) ? saved.order : [];
  const remaining = new Map(list.map((x) => [x.id, x]));
  const sorted = [];
  order.forEach((id) => {
    if (remaining.has(id)) { sorted.push(remaining.get(id)); remaining.delete(id); }
  });
  list.forEach((x, i) => {
    if (!remaining.has(x.id)) return;
    const prev = i > 0 ? list[i - 1].id : "";
    const at = sorted.findIndex((y) => y.id === prev);
    sorted.splice(at + 1, 0, x);
  });
  const hiddenMap = plainObject(saved.sections);
  return sorted.map((x) => Object.assign({}, x, { hidden: plainObject(hiddenMap[x.id]).hidden === true }));
}

function hasSectionFor(t, family, slot) {
  const ids = SLOT_SECTIONS[slot];
  if (!ids) return true;
  const have = new Set(templateSections(family).map((x) => x.id));
  return ids.some((id) => have.has(id));
}

function slotAllowed(t, family, slot) {
  if (!CATALOG.layouts.options[slot]) return false;
  if ((CATALOG.layouts.unsupported[family] || []).includes(slot)) return false;
  return hasSectionFor(t, family, slot);
}

function layoutChoices(family, slot) {
  const hidden = plainObject(CATALOG.layouts.hidden[family])[slot] || [];
  return CATALOG.layouts.options[slot].filter((o) => !hidden.includes(o.id));
}

/** What a template shows before a layout is picked (same as the editor's layoutDefault). */
function layoutDefault(family, slot) {
  const card = family === "blade" || family === "stonecut" || family === "studio12";
  if (slot === "hero") return family === "luxe" ? "overlay" : family === "studio12" ? "splitFlip" : "split";
  if (slot === "gallery") return family === "luxe" ? "four" : "three";
  if (slot === "shop" || slot === "team") return "cards";
  if (slot === "services") return card ? "cards" : "list";
  if (slot === "about") return "split";
  if (slot === "promo") return "stack";
  if (slot === "header") return "links";
  if (slot === "footer") return family === "stonecut" ? "split" : "center";
  return "";
}

function currentLayout(t, family, slot) {
  const saved = plainObject(t.webSectionLayouts)[slot];
  return saved || layoutDefault(family, slot);
}

/** Buttons this template shows that can take a look. */
function buttonsFor(family) {
  const prefixes = [BUTTON_PREFIX[family]].concat(SHARED_BUTTON_PREFIXES).filter(Boolean);
  return CATALOG.buttons.filter((k) => prefixes.some((p) => k.startsWith(p)));
}

function sectionHasPhoto(t, slot) {
  const ids = SLOT_SECTIONS[slot] || [];
  const photos = plainObject(t.webSectionPhotos);
  return ids.find((id) => plainObject(photos[id]).url) || null;
}

function footerSummary(t) {
  const f = plainObject(t.webFooter);
  const on = f.enabled === true;
  const out = { sharedFooter: on };
  if (on) {
    Object.keys(FOOTER_BLOCKS).forEach((arg) => {
      const key = FOOTER_BLOCKS[arg][0];
      out[arg] = typeof f[key] === "boolean" ? f[key] : FOOTER_BLOCK_DEFAULTS[key];
    });
    out.instagram = String(t.instagramHandle || "");
    out.facebook = String(f.facebook || "");
    out.tiktok = String(f.tiktok || "");
    out.links = (Array.isArray(f.links) ? f.links : []).map((l) => ({ label: String(plainObject(l).label || ""), url: String(plainObject(l).url || "") }));
  }
  return out;
}

async function designLayoutInfo(ctx, family) {
  const t = ctx.tenant;
  if (family === "charter") return null;
  const slots = Object.keys(CATALOG.layouts.options).filter((slot) => slotAllowed(t, family, slot));
  const layouts = slots.map((slot) => {
    const row = { slot, section: SLOT_LABELS[slot], now: currentLayout(t, family, slot), choices: layoutChoices(family, slot).map((o) => o.id + " (" + o.label + ")") };
    if (CATALOG.layouts.alignSlots.includes(slot)) row.align = { now: plainObject(t.webSectionLayouts)[slot + "Align"] || "template default", choices: SIDES };
    const photo = sectionHasPhoto(t, slot);
    if (photo) row.note = "This section has a photo set, which replaces its layouts until the photo is removed in the app.";
    return row;
  });
  const looks = plainObject(t.webButtonStyles);
  const buttons = buttonsFor(family).map((k) => {
    const now = currentText(t, k);
    return { button: k, label: now == null ? "" : short(now, 40), look: LOOKS.includes(looks[k]) ? looks[k] : "solid" };
  });
  const sections = orderedSections(t, family).map((x) => ({ section: x.id, label: x.label, hidden: x.hidden, ...(x.added ? { added: true } : {}) }));
  let products = [];
  try {
    const snap = await ctx.tenantRef.collection("products").get();
    products = snap.docs.map((d) => ({ id: d.id, p: d.data() || {} })).map(({ id, p }) => ({
      id, name: String(p.name || ""), price: Number(p.price) || 0,
      ...(Number(p.salePrice) > 0 ? { sale_price: Number(p.salePrice) } : {}),
      visible: p.isActive !== false, order: typeof p.sortOrder === "number" ? p.sortOrder : 999999,
    })).sort((a, b) => a.order - b.order || a.name.localeCompare(b.name)).slice(0, 40).map(({ order, ...rest }) => rest);
  } catch (e) {
    products = [];
  }
  const blocks = plainObject(t.webBlocks);
  const textBoxes = Object.keys(blocks).filter((id) => blocks[id] && blocks[id].type === "inline").map((id) => ({
    id, section: String(blocks[id].section || ""), at: blocks[id].anchor === "end" ? "end" : blocks[id].anchor ? "inside, next to an item" : "start",
    text: short(currentText(t, "wc.block." + id + ".body") || "", 80), ...(blocks[id].textAlign ? { align: blocks[id].textAlign } : {}),
  }));
  const addedInfo = addedSections(t).map((x) => {
    const b = blocks[x.id];
    return {
      section: x.id, type: b.type, title: short(currentText(t, "wc.block." + x.id + ".title") || "", 60),
      ...(b.type === "custom" ? { layout: CUSTOM_LAYOUTS.includes(b.layout) ? b.layout : "column" } : {}),
      ...(b.count ? { items: parseInt(b.count, 10) || 3 } : {}),
    };
  });
  const ph = photoRefs(t);
  const photos = {
    featured: ph.featured.map((u, i) => ({ ref: "featured:" + (i + 1), file: photoFile(u) })),
    gallery: ph.gallery.map((u, i) => ({ ref: "gallery:" + (i + 1), file: photoFile(u) })),
  };
  return {
    layouts,
    sections: { page: "home", order: sections },
    header: {
      brand: BRANDS.includes(t.webHeaderBrand) ? t.webHeaderBrand : "name",
      has_logo: !!t.logoUrl,
      logo_size: Number(t.webLogoHeight) || null,
      show_cart: t.webHeaderCart !== false,
    },
    buttons,
    footer: footerSummary(t),
    products,
    added_sections: addedInfo,
    custom_section_guide: customSectionGuide(),
    text_boxes: textBoxes,
    photos,
    limits: { added_sections: MAX_ADDED_SECTIONS, text_boxes: MAX_TEXT_BOXES, items_per_section: MAX_BLOCK_ITEMS },
  };
}

const customSectionGuide = () => ({
  when: "Built-in sections show real data from the app (services and prices, hours, FAQ, policies, shop, gallery). Use those for real data and edit their words with update_website_text. Use a custom section only for extras the template lacks: a promo banner, perks or reasons to choose the shop, how it works, a gift card or holiday offer. Don't recreate a price list, services list, or hours as a custom section: prices would go stale.",
  layouts: {
    banner: "One big centered promo: label, heading, a line of text, a button. Best for an offer or announcement.",
    cards: "A row of 2 to 4 cards (columns), each with an optional icon, a title, and a line. Best for perks, why choose us, or a few ways to book. 3 or 4 cards reads best.",
    steps: "Numbered steps, one per row. Best for how it works or what to expect.",
    column: "Plain words stacked: heading and text, plus an optional icon, label, and button. A photo added in the app turns any custom section into a photo-and-text split.",
  },
  style: "background or gradient, text_color, accent_color (buttons, icons, step numbers), corners (square, soft, round), spacing (tight, normal, roomy), align. Text colors are checked for readability. Everything stacks to one column on phones.",
  icons: BLOCK_ICON_NAMES,
  tips: [
    "Keep titles short (2 to 4 words) and card text to one or two lines.",
    "One custom section usually does the job; don't stack several in a row.",
    "Write only facts the owner gave you: never invent prices, offers, dates, or claims.",
    "The owner can tap and edit every word, icon and color later in the app or web editor.",
  ],
});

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
  const info = await designLayoutInfo(ctx, family);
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
    ...(info || {}),
    text,
    announcement: { on: !!t.siteAnnouncementEnabled, text: String(t.siteAnnouncementText || "") },
    notes: [
      "Change text with update_website_text, using the spot ids above. use_default puts a spot back to the template's own wording.",
      "The website name (wc.site.displayName) is the business's name. For a slogan or a new headline, use the headline spot (wc.<template>.heroTitle) or the tagline instead, and only change the name if the owner asks to rename the business.",
      "Change the template, palette, accent, or single colors with update_website_style. A new template starts on its own colors.",
      "Every change shows the owner a preview first and can be undone with restore_website_version.",
      info
        ? "Change layouts, alignment, which sections show and their order, the header (name or logo, size, cart icon), button looks, and the footer with update_website_layout, using the ids above."
        : "This template's layouts can't be changed from here.",
      "Design tips: keep one clear headline and one main button near the top; use \"Text over photo\" only when the shop has a strong hero photo; " +
        "keep long shop names on the header's Name setting; put the sections visitors want most (services, shop) first and hide what the shop doesn't use; " +
        "keep the footer simple, with extra links only for things customers ask for (gift cards, policies).",
      "Add, edit, or remove sections and text boxes with update_website_sections; sale prices, showing or hiding products, and product order with update_website_products; photo order with update_website_photos. New photos can't be uploaded from here; the owner adds those in the Get Bookking app.",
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


/** A link address: a web address, a domain, or a path on the site. No spaces, quotes, or tags. */
function cleanUrl(v) {
  const u = String(v == null ? "" : v).trim();
  if (!u || u.length > 200 || /[\s"'<>]/.test(u)) return "";
  if (/^(https?:\/\/|\/|mailto:|tel:)/i.test(u)) return u;
  return /^[a-z0-9][a-z0-9.-]*\.[a-z]{2,}([/?#].*)?$/i.test(u) ? u : "";
}

function cleanSocial(v) {
  const u = String(v == null ? "" : v).trim();
  return u.length > 100 || /[\s"'<>]/.test(u) ? null : u;
}

function planLayout(t, args) {
  const family = familyOf(t);
  if (family === "charter") return { error: "Charter shops have one fixed layout, so layouts can't be changed here." };
  const set = {};
  const mapMerge = {};
  const pagePatch = { hidden: {}, order: null };
  const lines = [];
  const merge = (field, key, value) => { (mapMerge[field] = mapMerge[field] || {})[key] = value; };

  /* Layouts and alignment */
  for (const c of Array.isArray(args.layouts) ? args.layouts : []) {
    const slot = String((c && c.slot) || "").trim().toLowerCase();
    if (!slotAllowed(t, family, slot)) {
      const ok = Object.keys(CATALOG.layouts.options).filter((x) => slotAllowed(t, family, x));
      return { error: "\"" + slot + "\" isn't a section with layouts on this shop's " + templateName(family) + " template. Use one of: " + ok.join(", ") + "." };
    }
    if (c.layout != null) {
      const choices = layoutChoices(family, slot);
      const want = String(c.layout).trim();
      const hit = choices.find((o) => o.id.toLowerCase() === want.toLowerCase() || o.label.toLowerCase() === want.toLowerCase());
      if (!hit) return { error: SLOT_LABELS[slot] + " layouts on " + templateName(family) + ": " + choices.map((o) => o.id + " (" + o.label + ")").join(", ") + "." };
      if (sectionHasPhoto(t, slot)) {
        return { error: "The " + SLOT_LABELS[slot] + " section has a photo set, which replaces its layouts. The owner can remove the photo in the Get Bookking app first." };
      }
      lines.push(SLOT_LABELS[slot] + " layout: " + currentLayout(t, family, slot) + " → " + hit.id + " (" + hit.label + ")");
      merge("webSectionLayouts", slot, hit.id);
    }
    if (c.align != null) {
      if (!CATALOG.layouts.alignSlots.includes(slot)) return { error: SLOT_LABELS[slot] + " has no alignment setting." };
      const a = String(c.align).trim().toLowerCase();
      if (!SIDES.includes(a)) return { error: "Alignment is one of: " + SIDES.join(", ") + "." };
      lines.push(SLOT_LABELS[slot] + " alignment: " + (plainObject(t.webSectionLayouts)[slot + "Align"] || "template default") + " → " + a);
      merge("webSectionLayouts", slot + "Align", a);
    }
    if (c.layout == null && c.align == null) return { error: "Each layouts entry needs a layout and/or align." };
  }

  /* Sections: hide, show, order */
  const known = orderedSections(t, family);
  const knownIds = new Set(known.map((x) => x.id));
  const sec = plainObject(args.sections);
  const idCheck = (id) => (knownIds.has(id) ? null : "\"" + id + "\" isn't a home page section. Use: " + known.map((x) => x.id).join(", ") + ".");
  for (const [arg, hide] of [["hide", true], ["show", false]]) {
    for (const raw of Array.isArray(sec[arg]) ? sec[arg] : []) {
      const id = String(raw || "").trim();
      const bad = idCheck(id);
      if (bad) return { error: bad };
      pagePatch.hidden[id] = hide;
      const label = known.find((x) => x.id === id).label;
      lines.push((hide ? "Hide " : "Show ") + label + " section");
    }
  }
  if (sec.order != null) {
    const order = (Array.isArray(sec.order) ? sec.order : []).map((x) => String(x || "").trim());
    if (!order.length) return { error: "sections.order is the list of section ids in the order they should appear." };
    for (const id of order) { const bad = idCheck(id); if (bad) return { error: bad }; }
    if (new Set(order).size !== order.length) return { error: "sections.order lists a section twice." };
    // Anything left out keeps its place after its usual neighbor, the same as on the site.
    pagePatch.order = order;
    lines.push("Section order: " + order.map((id) => known.find((x) => x.id === id).label).join(", "));
  }

  /* Header */
  const h = plainObject(args.header);
  if (h.brand != null) {
    const b = String(h.brand).trim().toLowerCase();
    if (!BRANDS.includes(b)) return { error: "header.brand is one of: " + BRANDS.join(", ") + "." };
    if (b !== "name" && !t.logoUrl) return { error: "There's no logo uploaded yet, so the header can only show the name. The owner can add a logo in the app." };
    set.webHeaderBrand = b;
    lines.push("Header shows: " + (BRANDS.includes(t.webHeaderBrand) ? t.webHeaderBrand : "name") + " → " + b);
  }
  if (h.logo_size != null) {
    const n = Math.round(Number(h.logo_size));
    if (!(n >= 24 && n <= 96)) return { error: "header.logo_size is a number from 24 to 96." };
    set.webLogoHeight = n;
    lines.push("Header size: " + (t.webLogoHeight || "default") + " → " + n);
  }
  if (h.show_cart != null) {
    set.webHeaderCart = h.show_cart === true || h.show_cart === "true";
    lines.push("Cart icon in the header: " + (set.webHeaderCart ? "on" : "off (it shows only once a visitor has something in their cart)"));
  }

  /* Button looks */
  const allowedButtons = new Set(buttonsFor(family));
  for (const c of Array.isArray(args.button_looks) ? args.button_looks : []) {
    const key = String((c && c.button) || "").trim();
    const look = String((c && c.look) || "").trim().toLowerCase();
    if (!allowedButtons.has(key)) return { error: "\"" + key + "\" isn't a button on this template. Use the button ids from get_website_design." };
    if (!LOOKS.includes(look)) return { error: "A button look is one of: " + LOOKS.join(", ") + "." };
    lines.push("Button \"" + short(currentText(t, key) || key, 30) + "\" look: " + (plainObject(t.webButtonStyles)[key] || "solid") + " → " + look);
    merge("webButtonStyles", key, look === "solid" ? null : look);
  }

  /* Footer */
  const f = plainObject(args.footer);
  if (Object.keys(f).length) {
    if (f.use_shared_footer != null) {
      const on = f.use_shared_footer === true || f.use_shared_footer === "true";
      merge("webFooter", "enabled", on);
      lines.push(on ? "Footer: use the Get Bookking footer" : "Footer: back to the template's own footer");
    }
    const sharedOn = f.use_shared_footer != null ? (f.use_shared_footer === true || f.use_shared_footer === "true") : plainObject(t.webFooter).enabled === true;
    const sharedChange = Object.keys(f).some((k) => k !== "use_shared_footer");
    if (sharedChange && !sharedOn) return { error: "Footer details only show with the Get Bookking footer. Set footer.use_shared_footer to true too." };
    for (const [arg, [key, label]] of Object.entries(FOOTER_BLOCKS)) {
      if (f[arg] == null) continue;
      const on = f[arg] === true || f[arg] === "true";
      merge("webFooter", key, on);
      lines.push("Footer " + label.toLowerCase() + ": " + (on ? "on" : "off"));
    }
    if (f.instagram != null) {
      const v = cleanSocial(f.instagram);
      if (v == null) return { error: "That Instagram handle has spaces or odd characters." };
      set.instagramHandle = v.replace(/^@/, "");
      lines.push("Footer Instagram: " + (set.instagramHandle ? "@" + set.instagramHandle : "(blank)"));
    }
    for (const net of ["facebook", "tiktok"]) {
      if (f[net] == null) continue;
      const v = cleanSocial(f[net]);
      if (v == null) return { error: "That " + net + " handle or link has spaces or odd characters." };
      merge("webFooter", net, v);
      lines.push("Footer " + net + ": " + (v || "(blank)"));
    }
    if (f.links != null) {
      const links = Array.isArray(f.links) ? f.links : [];
      if (links.length > FOOTER_MAX_LINKS) return { error: "The footer takes up to " + FOOTER_MAX_LINKS + " extra links." };
      const clean = [];
      for (const l of links) {
        const label = cleanText(plainObject(l).label);
        const url = cleanUrl(plainObject(l).url);
        if (!label || label.length > 40) return { error: "Each footer link needs a label of up to 40 characters." };
        if (!url) return { error: "\"" + short(label, 30) + "\" needs a web address like example.com/gift-cards (no spaces)." };
        clean.push({ label, url });
      }
      merge("webFooter", "links", clean);
      lines.push("Footer extra links: " + (clean.length ? clean.map((l) => l.label).join(", ") : "none"));
    }
  }

  if (!lines.length) return { error: "Nothing to change. Give layouts, sections, header, button_looks, or footer." };
  const hasPage = Object.keys(pagePatch.hidden).length || pagePatch.order;
  return {
    run: {
      kind: "website",
      summary: "Layout: " + lines.length + " change" + (lines.length === 1 ? "" : "s"),
      set,
      mapMerge,
      ...(hasPage ? { pagePatch } : {}),
    },
    preview: "Change the website's layout:\n- " + lines.join("\n- "),
  };
}


/* ── Added sections, text boxes, products, photos ── */

const MAX_ADDED_SECTIONS = 8;
const MAX_TEXT_BOXES = 20;
const MAX_BLOCK_ITEMS = 12;
const BLOCK_TYPES = ["text", "custom", "faq", "policies", "hours"];
const CUSTOM_LAYOUTS = ["column", "banner", "cards", "steps"];
const CUSTOM_CORNERS = { square: "square", soft: "soft", round: "round" };
const CUSTOM_SPACING = ["tight", "normal", "roomy"];
const isTextLike = (type) => type === "text" || type === "custom";
/** Built-in sections a custom one should not copy: real data (services, hours, FAQ) lives in those. */
const BUILT_IN_TITLE = /^\s*(price list|prices|pricing|our services|services|service menu|menu|hours|opening hours|business hours|faq|faqs|frequently asked questions|policies)\s*$/i;

function newBlockId() {
  const rand = Math.random().toString(36).slice(2, 6).padEnd(4, "0");
  return "blk-" + Date.now().toString(36) + rand;
}

function words(v, max, what) {
  const text = cleanText(v);
  if (text.length > max) return { error: what + " can be at most " + max + " characters (this one is " + text.length + ")." };
  return { text };
}

/** Copy keys and the item count for an added section's words. Empty means the owner wrote nothing. */
function blockCopy(id, type, a) {
  const copySet = {};
  const out = { copySet, count: null };
  if (a.title != null) {
    const w = words(a.title, 80, "A section title");
    if (w.error) return w;
    copySet["wc.block." + id + ".title"] = w.text;
  }
  if (isTextLike(type) && a.body != null) {
    const w = words(a.body, 2000, "Section text");
    if (w.error) return w;
    copySet["wc.block." + id + ".body"] = w.text;
  }
  if (type === "custom" && a.pieces != null) {
    const pieces = Array.isArray(a.pieces) ? a.pieces : [];
    if (!pieces.length || pieces.length > MAX_BLOCK_ITEMS) return { error: "A custom section takes 1 to " + MAX_BLOCK_ITEMS + " pieces (cards or steps)." };
    const icons = [];
    for (let i = 0; i < pieces.length; i++) {
      const pc = plainObject(pieces[i]);
      const title = words(pc.title, 80, "A card or step title");
      if (title.error) return title;
      const text = words(pc.text, 500, "A card or step's text");
      if (text.error) return text;
      const icon = String(pc.icon == null ? "" : pc.icon).trim().toLowerCase();
      if (icon && !BLOCK_ICON_NAMES.includes(icon)) return { error: "Icons: " + BLOCK_ICON_NAMES.join(", ") + " (or leave empty for none)." };
      copySet["wc.block." + id + ".t" + (i + 1)] = title.text;
      copySet["wc.block." + id + ".b" + (i + 1)] = text.text;
      icons.push(icon);
    }
    out.count = pieces.length;
    out.itemIcons = icons;
  }
  if ((type === "faq" || type === "policies") && a.items != null) {
    const items = Array.isArray(a.items) ? a.items : [];
    if (!items.length || items.length > MAX_BLOCK_ITEMS) return { error: "A " + (type === "faq" ? "Questions" : "Policies") + " section takes 1 to " + MAX_BLOCK_ITEMS + " items." };
    items.forEach((item, i) => {
      const q = cleanText(plainObject(item).question);
      const ans = cleanText(plainObject(item).answer);
      copySet["wc.block." + id + ".q" + (i + 1)] = q;
      copySet["wc.block." + id + ".a" + (i + 1)] = ans;
    });
    for (const [k, val] of Object.entries(copySet)) {
      if (/\.q\d+$/.test(k) && val.length > 200) return { error: "A question or policy name can be at most 200 characters." };
      if (/\.a\d+$/.test(k) && val.length > 1500) return { error: "An answer can be at most 1500 characters." };
    }
    out.count = items.length;
  }
  return out;
}

/** WCAG contrast ratio between two #RRGGBB colors. */
function contrastRatio(a, b) {
  const lum = (h) => {
    const n = [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16) / 255)
      .map((v) => (v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)));
    return 0.2126 * n[0] + 0.7152 * n[1] + 0.0722 * n[2];
  };
  const l1 = lum(a);
  const l2 = lum(b);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

const GRADIENT_DIRS = ["down", "up", "left", "right", "down-right", "down-left", "up-right", "up-left", "radial"];
const GRADIENT_DIR_ALIASES = { glow: "radial", diagonal: "down-right" };
const BLOCK_ICON_NAMES = ["tree", "snowflake", "gift", "star", "heart", "scissors", "calendar", "clock", "check", "sparkle", "phone", "pin", "card", "chat", "camera"];
const BLOCK_LINK_PAGES = ["home", "book", "shop", "gallery", "about", "team"];

/** A button destination: one of the site's pages, or a web, email, or phone link. '' when unusable. */
function cleanBlockLink(v) {
  const raw = String(v == null ? "" : v).trim();
  if (BLOCK_LINK_PAGES.includes(raw.toLowerCase())) return raw.toLowerCase();
  if (!raw || raw.length > 200 || /[\s"'<>]/.test(raw)) return "";
  if (/^(https?:\/\/|mailto:|tel:)/i.test(raw)) return raw;
  return /^[a-z0-9][a-z0-9.-]*\.[a-z]{2,}([/?#].*)?$/i.test(raw) ? raw : "";
}

/**
 * Look and extras for an added section: icon, label above the heading, button, and colors.
 * Colors are saved the way the editors save them, so they show in (and can be changed from) the editors too.
 */
function blockLook(id, type, a, existing) {
  const out = { entry: {}, copySet: {}, mapMerge: {}, lines: [] };
  const merge = (field, key, val) => { (out.mapMerge[field] = out.mapMerge[field] || {})[key] = val; };
  const colorOf = (v, what) => {
    const c = hex(v);
    return c ? { c } : { error: what + " needs a color like #7A1F2B." };
  };
  const onlyText = (what) => (isTextLike(type) ? null : { error: what + " is only for text and custom sections." });
  const onlyCustom = (what) => (type === "custom" ? null : { error: what + " is only for custom sections." });
  if (a.layout != null) {
    const bad = onlyCustom("A layout"); if (bad) return bad;
    const layout = String(a.layout).trim().toLowerCase();
    if (!CUSTOM_LAYOUTS.includes(layout)) return { error: "Layouts: " + CUSTOM_LAYOUTS.join(", ") + "." };
    out.entry.layout = layout;
    out.lines.push("layout: " + layout);
  }
  if (a.columns != null) {
    const bad = onlyCustom("Columns"); if (bad) return bad;
    const n = parseInt(a.columns, 10);
    if (isNaN(n) || n < 2 || n > 4) return { error: "Columns is 2, 3, or 4 (cards per row on a wide screen; phones always show one)." };
    out.entry.cols = n;
    out.lines.push(n + " columns");
  }
  if (a.corners != null) {
    const bad = onlyCustom("Corners"); if (bad) return bad;
    const c = CUSTOM_CORNERS[String(a.corners).trim().toLowerCase()];
    if (!c) return { error: "Corners: square, soft, or round." };
    out.entry.radius = c;
    out.lines.push(c + " corners");
  }
  if (a.spacing != null) {
    const bad = onlyCustom("Spacing"); if (bad) return bad;
    const sp = String(a.spacing).trim().toLowerCase();
    if (!CUSTOM_SPACING.includes(sp)) return { error: "Spacing: tight, normal, or roomy." };
    out.entry.space = sp;
    out.lines.push(sp + " spacing");
  }
  if (a.align != null) {
    const bad = onlyText("Alignment"); if (bad) return bad;
    const al = String(a.align).trim().toLowerCase();
    if (al !== "left" && al !== "center") return { error: "Alignment: left or center." };
    out.entry.align = al;
    out.lines.push("align " + al);
  }
  if (a.icon != null) {
    const bad = onlyText("An icon"); if (bad) return bad;
    const icon = String(a.icon).trim().toLowerCase();
    if (icon && !BLOCK_ICON_NAMES.includes(icon)) return { error: "Icons: " + BLOCK_ICON_NAMES.join(", ") + " (or leave empty for none)." };
    out.entry.icon = icon || null;
    out.lines.push(icon ? "icon: " + icon : "no icon");
  }
  if (a.kicker != null) {
    const bad = onlyText("A label above the heading"); if (bad) return bad;
    const w = words(a.kicker, 60, "The label above the heading");
    if (w.error) return w;
    out.copySet["wc.block." + id + ".kicker"] = w.text;
    out.lines.push("label \"" + short(w.text, 40) + "\"");
  }
  if (a.button != null) {
    const bad = onlyText("A button"); if (bad) return bad;
    const b = plainObject(a.button);
    const w = words(b.label, 30, "The button label");
    if (w.error) return w;
    const link = cleanBlockLink(b.link);
    if (w.text && !link) return { error: "The button needs a link: " + BLOCK_LINK_PAGES.join(", ") + ", or a web address like example.com/gifts." };
    out.copySet["wc.block." + id + ".cta"] = w.text;
    out.entry.link = w.text ? link : null;
    out.lines.push(w.text ? "button \"" + w.text + "\" → " + link : "no button");
  }
  // A gradient (or fade) replaces the plain background. Fade out ends in transparent, so it melts into the page.
  let grad = null;
  if (a.gradient != null) {
    const g = plainObject(a.gradient);
    const from = hex(g.from);
    if (!from) return { error: "A gradient needs a from color like #7A1F2B." };
    const fade = g.to === "transparent" || g.fade === true;
    const to = fade ? "transparent" : hex(g.to);
    if (!to) return { error: "A gradient needs a to color like #2A0A10, or fade: true to fade out." };
    let dir = String(g.direction || "down").trim().toLowerCase().replace(/[\s_]+/g, "-");
    dir = GRADIENT_DIR_ALIASES[dir] || dir;
    if (!GRADIENT_DIRS.includes(dir)) return { error: "Gradient direction is one of: down, up, left, right, down-right, down-left, up-right, up-left, glow (a round glow from the center). The direction is where the color flows to: down means From at the top and To at the bottom." };
    grad = { from, to, dir };
    // The plain color under it is the "from" color, so readable-text rules and the editors' color wells agree.
    a = Object.assign({}, a, { background: from });
    merge("webSurfaceGradients", "block." + id, grad);
    out.lines.push((fade ? "fade " : "gradient ") + from + (fade ? "" : " to " + to) + ", " + dir);
  } else if (a.background != null) {
    merge("webSurfaceGradients", "block." + id, null);
  }
  if (a.background != null) {
    const r = colorOf(a.background, "The background"); if (r.error) return r;
    merge("webSurfaceColors", "block." + id, r.c);
    if (!grad) out.lines.push("background " + r.c);
  }
  if (a.background != null && a.text_color == null) {
    // No text color given: pick whichever of white or near-black reads better against every color the background uses.
    const colors = grad ? [grad.from].concat(grad.to === "transparent" ? [] : [grad.to]) : [hex(a.background)];
    const score = (t) => Math.min(...colors.map((c) => contrastRatio(c, t)));
    const text = score("#FFFFFF") >= score("#1A1A1A") ? "#FFFFFF" : "#1A1A1A";
    a = Object.assign({}, a, { text_color: text, __autoText: true });
  }
  if (a.text_color != null) {
    const r = colorOf(a.text_color, "The text color"); if (r.error) return r;
    const bgNow = hex(a.background);
    if (bgNow) {
      const against = grad && grad.to !== "transparent" ? [grad.from, grad.to] : [bgNow];
      const worst = Math.min(...against.map((c) => contrastRatio(c, r.c)));
      if (worst < 3) return { error: "Text " + r.c + " on background " + against.join(" to ") + " is hard to read (contrast " + (Math.round(worst * 10) / 10) + ":1, it should be at least 3:1). Pick a lighter or darker text color." };
    }
    ["title", "body", "kicker"].concat(Array.from({ length: MAX_BLOCK_ITEMS }, (_, i) => ["q", "a", "t", "b"].map((p) => p + (i + 1))).reduce((x, y) => x.concat(y), []))
      .forEach((f) => merge("webTextColors", "wc.block." + id + "." + f, r.c));
    out.lines.push("text " + r.c + (a.__autoText ? " (picked to be readable)" : ""));
  }
  if (a.accent_color != null) {
    const r = colorOf(a.accent_color, "The accent color"); if (r.error) return r;
    if (isTextLike(type)) { out.entry.accent = r.c; merge("webButtonColors", "wc.block." + id + ".cta", r.c); }
    out.lines.push("accent " + r.c);
  }
  return out;
}

/** Which built-in section a custom section's title looks like (or ''). */
function builtInDuplicate(title) {
  if (!title || !BUILT_IN_TITLE.test(title)) return "";
  const k = title.trim().toLowerCase();
  if (/hour/.test(k)) return "hours";
  if (/faq|question/.test(k)) return "FAQ";
  if (/polic/.test(k)) return "policies";
  return "services";
}

function planSections(t, args) {
  const family = familyOf(t);
  if (family === "charter") return { error: "Charter shops have one fixed layout, so sections can't be changed here." };
  const lines = [];
  const mapMerge = {};
  const copySet = {};
  const copyRemove = [];
  const copyRemovePrefix = [];
  const merge = (field, key, value) => { (mapMerge[field] = mapMerge[field] || {})[key] = value; };
  const known = orderedSections(t, family);
  let order = known.map((x) => x.id);
  const blocks = plainObject(t.webBlocks);
  const added = addedSections(t);
  const addedIds = new Set(added.map((x) => x.id));
  const inline = Object.keys(blocks).filter((id) => plainObject(blocks[id]).type === "inline");
  const removedSections = new Set();
  const pageClear = [];
  const prefixRemove = {};

  /* Remove added sections (and the text boxes inside them) */
  for (const raw of Array.isArray(args.remove) ? args.remove : []) {
    const id = String(raw || "").trim();
    if (!addedIds.has(id)) return { error: "\"" + id + "\" isn't a section you can remove. Only sections added by the owner can be removed; template sections can be hidden with update_website_layout." };
    removedSections.add(id);
    merge("webBlocks", id, null);
    merge("webSectionPhotos", id, null);
    merge("webSurfaceColors", "block." + id, null);
    merge("webSurfaceGradients", "block." + id, null);
    merge("webButtonColors", "wc.block." + id + ".cta", null);
    prefixRemove.webTextColors = (prefixRemove.webTextColors || []).concat("wc.block." + id + ".");
    copyRemovePrefix.push("wc.block." + id + ".");
    pageClear.push(id);
    order = order.filter((x) => x !== id);
    lines.push("Remove the " + addedLabel(blocks[id].type) + " section (" + short(currentText(t, "wc.block." + id + ".title") || id, 40) + ") and its words");
  }
  for (const id of inline) {
    if (removedSections.has(String(blocks[id].section))) {
      merge("webBlocks", id, null);
      copyRemovePrefix.push("wc.block." + id + ".");
    }
  }

  /* Edit added sections */
  for (const e of Array.isArray(args.edit) ? args.edit : []) {
    const id = String(plainObject(e).section || "").trim();
    if (!addedIds.has(id) || removedSections.has(id)) return { error: "\"" + id + "\" isn't an added section. Use a section id from get_website_design that's marked added." };
    const type = blocks[id].type;
    const c = blockCopy(id, type, e);
    if (c.error) return c;
    const look = blockLook(id, type, e, blocks[id]);
    if (look.error) return look;
    if (!Object.keys(c.copySet).length && !look.lines.length) return { error: "Say what to change in " + id + ": title, body, items, icon, label, button, or colors." };
    Object.assign(copySet, c.copySet, look.copySet);
    for (const [field, m] of Object.entries(look.mapMerge)) for (const [k, v] of Object.entries(m)) merge(field, k, v);
    if (Object.keys(look.entry).length) {
      const next = Object.assign({}, mapMerge.webBlocks && mapMerge.webBlocks[id] || blocks[id]);
      for (const [k, v] of Object.entries(look.entry)) { if (v === null) delete next[k]; else next[k] = v; }
      merge("webBlocks", id, next);
    }
    if (c.count != null) {
      const prev = parseInt(blocks[id].count, 10) || 3;
      for (let i = c.count + 1; i <= prev; i++) {
        copyRemove.push("wc.block." + id + ".q" + i, "wc.block." + id + ".a" + i, "wc.block." + id + ".t" + i, "wc.block." + id + ".b" + i);
      }
      const base = mapMerge.webBlocks && mapMerge.webBlocks[id] || blocks[id];
      merge("webBlocks", id, Object.assign({}, base, { count: c.count }, c.itemIcons ? { itemIcons: c.itemIcons } : {}));
    }
    if (type === "custom") {
      const layoutNow = look.entry.layout || blocks[id].layout || "column";
      if ((layoutNow === "cards" || layoutNow === "steps") && !(c.count != null || parseInt(blocks[id].count, 10) > 0)) {
        return { error: "A cards or steps section needs pieces: a list of { title, text, icon }." };
      }
    }
    lines.push("Change the " + addedLabel(type) + " section (" + short(currentText(t, "wc.block." + id + ".title") || id, 40) + "): " +
      Object.keys(c.copySet).filter((k) => /\.(title|body)$/.test(k)).map((k) => k.split(".").pop()).concat(c.count != null ? [c.count + " items"] : []).concat(look.lines).join(", "));
  }

  /* Add sections */
  const adds = Array.isArray(args.add) ? args.add : [];
  const remainingSlots = MAX_ADDED_SECTIONS - (added.length - removedSections.size);
  if (adds.length > remainingSlots) return { error: "A page can have up to " + MAX_ADDED_SECTIONS + " added sections (this one has room for " + Math.max(0, remainingSlots) + " more)." };
  for (const a of adds) {
    const type = String(plainObject(a).type || "").trim().toLowerCase();
    if (!BLOCK_TYPES.includes(type)) return { error: "A section type is one of: " + BLOCK_TYPES.join(", ") + "." };
    if (type === "text" && a.body == null) return { error: "A text section needs a body (and usually a title)." };
    if (type === "custom") {
      const layoutIn = String(a.layout == null ? "column" : a.layout).trim().toLowerCase();
      if ((layoutIn === "cards" || layoutIn === "steps") && a.pieces == null) return { error: "A " + layoutIn + " section needs pieces: a list of { title, text, icon }." };
      if ((layoutIn === "column" || layoutIn === "banner") && a.title == null && a.body == null) return { error: "A " + layoutIn + " section needs a title or body." };
      if (a.pieces != null && layoutIn !== "cards" && layoutIn !== "steps") return { error: "Pieces are for the cards and steps layouts." };
    }
    if ((type === "faq" || type === "policies") && a.items == null) return { error: "A " + type + " section needs items: a list of { question, answer }." };
    const id = newBlockId() + (adds.indexOf(a) ? String(adds.indexOf(a)) : "");
    const c = blockCopy(id, type, a);
    if (c.error) return c;
    const look = blockLook(id, type, a, {});
    if (look.error) return look;
    Object.assign(copySet, c.copySet, look.copySet);
    for (const [field, m] of Object.entries(look.mapMerge)) for (const [k, v] of Object.entries(m)) merge(field, k, v);
    const entry = { type, page: "home" };
    if (type === "faq" || type === "policies") entry.count = c.count;
    if (type === "custom") {
      entry.layout = "column";
      if (c.count != null) { entry.count = c.count; entry.itemIcons = c.itemIcons; }
    }
    for (const [k, v] of Object.entries(look.entry)) { if (v !== null) entry[k] = v; }
    if (type === "custom" && builtInDuplicate(c.copySet["wc.block." + id + ".title"])) {
      lines.push("Heads up: the site already has a built-in " + builtInDuplicate(c.copySet["wc.block." + id + ".title"]) + " section that shows real data from the app. Prefer that one, and keep this custom section for extras.");
    }
    merge("webBlocks", id, entry);
    let at = order.length;
    if (a.after != null) {
      const idx = order.indexOf(String(a.after).trim());
      if (idx === -1) return { error: "\"" + a.after + "\" isn't a section on the home page to place it after. Use a section id from get_website_design." };
      at = idx + 1;
    }
    order.splice(at, 0, id);
    lines.push("Add a " + addedLabel(type) + " section" + (c.copySet["wc.block." + id + ".title"] ? " \"" + short(c.copySet["wc.block." + id + ".title"], 50) + "\"" : "") +
      (look.lines.length ? " (" + look.lines.join(", ") + ")" : "") + " " +
      (at >= order.length - 1 ? "at the end of the home page" : "after " + (known.concat(added).find((x) => x.id === order[at - 1]) || { label: "the section above" }).label));
  }

  /* Text boxes inside sections */
  const tb = plainObject(args.text_boxes);
  let boxCount = inline.filter((id) => !removedSections.has(String(blocks[id].section))).length;
  for (const id of (Array.isArray(tb.remove) ? tb.remove : []).map((x) => String(x || "").trim())) {
    if (!inline.includes(id)) return { error: "\"" + id + "\" isn't a text box. Use an id from text_boxes in get_website_design." };
    merge("webBlocks", id, null);
    copyRemovePrefix.push("wc.block." + id + ".");
    boxCount -= 1;
    lines.push("Remove the text box \"" + short(currentText(t, "wc.block." + id + ".body"), 50) + "\"");
  }
  for (const e of Array.isArray(tb.edit) ? tb.edit : []) {
    const id = String(plainObject(e).id || "").trim();
    if (!inline.includes(id) || (tb.remove || []).includes(id)) return { error: "\"" + id + "\" isn't a text box. Use an id from text_boxes in get_website_design." };
    if (e.text != null) {
      const w = words(e.text, 1500, "Text box words");
      if (w.error) return w;
      copySet["wc.block." + id + ".body"] = w.text;
      lines.push("Change the text box: \"" + short(currentText(t, "wc.block." + id + ".body"), 40) + "\" → \"" + short(w.text, 60) + "\"");
    }
    if (e.align != null) {
      const a = String(e.align).trim().toLowerCase();
      if (!SIDES.includes(a)) return { error: "Text box alignment is one of: " + SIDES.join(", ") + "." };
      merge("webBlocks", id, Object.assign({}, blocks[id], { textAlign: a }));
      lines.push("Align the text box " + a);
    }
  }
  const validTargets = new Set(known.map((x) => x.id).concat(adds.length ? Object.keys(mapMerge.webBlocks || {}).filter((k) => mapMerge.webBlocks[k] && mapMerge.webBlocks[k].type && mapMerge.webBlocks[k].type !== "inline") : []));
  for (const a of Array.isArray(tb.add) ? tb.add : []) {
    const section = String(plainObject(a).section || "").trim();
    if (!validTargets.has(section) || removedSections.has(section)) return { error: "\"" + section + "\" isn't a home page section for a text box. Use: " + known.map((x) => x.id).join(", ") + "." };
    const where = String(a.at || "end").trim().toLowerCase();
    if (!["start", "end"].includes(where)) return { error: "text_boxes.add.at is start or end of the section." };
    const w = words(a.text, 1500, "Text box words");
    if (w.error) return w;
    if (!w.text) return { error: "A text box needs words." };
    if (boxCount >= MAX_TEXT_BOXES) return { error: "You can have up to " + MAX_TEXT_BOXES + " text boxes." };
    boxCount += 1;
    const id = newBlockId() + "t" + boxCount;
    const entry = { type: "inline", page: "home", section, anchor: where === "end" ? "end" : "", pos: where === "end" ? "after" : "before", index: 0 };
    if (a.align != null) {
      const al = String(a.align).trim().toLowerCase();
      if (!SIDES.includes(al)) return { error: "Text box alignment is one of: " + SIDES.join(", ") + "." };
      entry.textAlign = al;
    }
    merge("webBlocks", id, entry);
    copySet["wc.block." + id + ".body"] = w.text;
    lines.push("Add a text box at the " + where + " of the " + ((known.find((x) => x.id === section) || { label: section }).label) + " section: \"" + short(w.text, 60) + "\"");
  }

  if (!lines.length) return { error: "Nothing to change. Give add, edit, remove, or text_boxes." };
  const orderChanged = order.join() !== known.map((x) => x.id).join();
  return {
    run: {
      kind: "website",
      summary: "Sections: " + lines.length + " change" + (lines.length === 1 ? "" : "s"),
      mapMerge,
      copySet,
      copyRemove,
      copyRemovePrefix,
      ...(Object.keys(prefixRemove).length ? { mapPrefixRemove: prefixRemove } : {}),
      ...(orderChanged || pageClear.length ? { pagePatch: { hidden: {}, order, clear: pageClear } } : {}),
    },
    preview: "Change the website's sections:\n- " + lines.join("\n- "),
  };
}

async function loadProducts(ctx) {
  const snap = await ctx.tenantRef.collection("products").get();
  return snap.docs.map((d) => {
    const p = d.data() || {};
    return {
      id: d.id, name: String(p.name || ""), price: Number(p.price) || 0,
      salePrice: Number(p.salePrice) > 0 ? Number(p.salePrice) : 0,
      visible: p.isActive !== false, order: typeof p.sortOrder === "number" ? p.sortOrder : 999999,
    };
  }).sort((a, b) => a.order - b.order || a.name.localeCompare(b.name));
}

function findProduct(list, ref) {
  const want = String(ref == null ? "" : ref).trim().toLowerCase();
  if (!want) return { error: "Each change needs a product (its id or exact name)." };
  const byId = list.find((p) => p.id.toLowerCase() === want);
  if (byId) return { product: byId };
  const byName = list.filter((p) => p.name.toLowerCase() === want);
  if (byName.length === 1) return { product: byName[0] };
  if (byName.length > 1) return { error: "More than one product is called \"" + ref + "\". Use the product id from get_website_design." };
  return { error: "No product matches \"" + ref + "\". Use a product id or exact name from get_website_design." };
}

async function planProducts(ctx, args) {
  const list = await loadProducts(ctx);
  if (!list.length) return { error: "This shop has no products yet. Products are added in the Get Bookking app." };
  const ops = new Map();
  const lines = [];
  const money = (n) => "$" + (Math.round(n * 100) / 100).toFixed(2);
  const op = (p) => { if (!ops.has(p.id)) ops.set(p.id, { id: p.id, set: {} }); return ops.get(p.id); };

  for (const c of Array.isArray(args.changes) ? args.changes : []) {
    const found = findProduct(list, plainObject(c).product);
    if (found.error) return found;
    const p = found.product;
    if (c.sale_price !== undefined) {
      const raw = c.sale_price;
      if (raw === null || Number(raw) === 0) {
        op(p).set.salePrice = null;
        lines.push(p.name + ": sale ends (back to " + money(p.price) + ")");
      } else {
        const n = Math.round(Number(raw) * 100) / 100;
        if (!(n > 0)) return { error: "A sale price is a number like 18.50." };
        if (n >= p.price) return { error: "The sale price for " + p.name + " needs to be lower than its price (" + money(p.price) + ")." };
        op(p).set.salePrice = n;
        lines.push(p.name + ": " + money(p.price) + " → sale " + money(n));
      }
    }
    if (c.visible !== undefined) {
      const on = c.visible === true || c.visible === "true";
      op(p).set.isActive = on;
      lines.push(p.name + ": " + (on ? "shown on the site" : "hidden from the site"));
    }
    if (c.sale_price === undefined && c.visible === undefined) return { error: "Each change for " + p.name + " needs sale_price and/or visible." };
  }

  if (args.order != null) {
    const refs = Array.isArray(args.order) ? args.order : [];
    if (!refs.length) return { error: "order is the list of products (ids or exact names), first to last." };
    const picked = [];
    for (const r of refs) {
      const found = findProduct(list, r);
      if (found.error) return found;
      if (picked.some((x) => x.id === found.product.id)) return { error: "order lists \"" + found.product.name + "\" twice." };
      picked.push(found.product);
    }
    const next = picked.concat(list.filter((p) => !picked.some((x) => x.id === p.id)));
    next.forEach((p, i) => { if (p.order !== i) op(p).set.sortOrder = i; });
    lines.push("Product order: " + next.map((p) => p.name).join(", "));
  }

  if (!lines.length) return { error: "Nothing to change. Give changes (sale_price, visible) and/or order." };
  return {
    run: { kind: "website", summary: "Products: " + lines.length + " change" + (lines.length === 1 ? "" : "s"), productOps: Array.from(ops.values()) },
    preview: "Change the shop's products:\n- " + lines.join("\n- "),
  };
}

function photoRefs(t) {
  const featured = Array.isArray(t.featuredWorkImages) ? t.featuredWorkImages.filter((u) => typeof u === "string") : [];
  const gallery = Array.isArray(t.galleryImages) ? t.galleryImages.filter((u) => typeof u === "string") : [];
  const map = {};
  featured.forEach((u, i) => { map["featured:" + (i + 1)] = u; });
  gallery.forEach((u, i) => { map["gallery:" + (i + 1)] = u; });
  return { featured, gallery, map };
}

function photoFile(url) {
  try {
    const last = decodeURIComponent(String(url).split("?")[0].split("/").pop() || "");
    return last.slice(-40);
  } catch (e) {
    return "";
  }
}

function planPhotos(t, args) {
  const { featured, gallery, map } = photoRefs(t);
  const lists = { featured: Array.isArray(args.featured) ? args.featured : null, gallery: Array.isArray(args.gallery) ? args.gallery : null };
  const remove = (Array.isArray(args.remove) ? args.remove : []).map((x) => String(x).trim());
  if (!lists.featured && !lists.gallery && !remove.length) return { error: "Give the new featured list and/or gallery list, or photos to remove, using refs like featured:1 or gallery:3 from get_website_design." };
  const used = new Set();
  const out = {};
  const resolve = (refs, label) => refs.map((r) => {
    const ref = String(r || "").trim().toLowerCase();
    if (!map[ref]) return { error: "\"" + r + "\" isn't a photo. Photos are: " + Object.keys(map).join(", ") + "." };
    if (used.has(ref)) return { error: "\"" + ref + "\" is listed twice." };
    used.add(ref);
    return { url: map[ref] };
  });
  for (const key of ["featured", "gallery"]) {
    if (!lists[key]) { out[key] = null; continue; }
    const r = resolve(lists[key], key);
    const bad = r.find((x) => x.error);
    if (bad) return { error: bad.error };
    out[key] = r.map((x) => x.url);
  }
  for (const ref of remove) {
    if (!map[ref]) return { error: "\"" + ref + "\" isn't a photo to remove." };
    if (used.has(ref)) return { error: "\"" + ref + "\" can't be both kept and removed." };
  }
  // A list you don't send stays as it is (minus anything in remove), so its photos count as kept.
  const untouched = new Set();
  for (const key of ["featured", "gallery"]) {
    if (out[key]) continue;
    (key === "featured" ? featured : gallery).forEach((_, i) => untouched.add(key + ":" + (i + 1)));
  }
  const missing = Object.keys(map).filter((ref) => !used.has(ref) && !untouched.has(ref) && !remove.includes(ref));
  if (missing.length) return { error: "These photos aren't in either list: " + missing.join(", ") + ". Place them, or list them in remove to take them off the site." };
  // Photos moved out of an untouched list would be duplicated.
  for (const ref of used) {
    const from = ref.split(":")[0];
    if (!lists[from]) return { error: "To move " + ref + " into another list, send the " + from + " list too." };
  }
  for (const key of ["featured", "gallery"]) {
    if (out[key] || !remove.some((r) => r.startsWith(key + ":"))) continue;
    out[key] = (key === "featured" ? featured : gallery).filter((_, i) => !remove.includes(key + ":" + (i + 1)));
  }
  const set = {};
  const lines = [];
  if (out.featured) { set.featuredWorkImages = out.featured; lines.push("Featured work photos: " + out.featured.length + " left"); }
  if (out.gallery) { set.galleryImages = out.gallery; lines.push("Gallery photos: " + out.gallery.length + " left"); }
  if (remove.length) lines.push("Take " + remove.length + " photo" + (remove.length === 1 ? "" : "s") + " off the site (" + remove.join(", ") + "). The photo files stay saved");
  const same = (a, b) => a.length === b.length && a.every((u, i) => u === b[i]);
  if ((!set.featuredWorkImages || same(set.featuredWorkImages, featured)) && (!set.galleryImages || same(set.galleryImages, gallery))) {
    return { error: "Nothing would change: the photos are already in that order." };
  }
  return {
    run: { kind: "website", summary: "Photos: " + lines.length + " change" + (lines.length === 1 ? "" : "s"), set },
    preview: "Rearrange the website's photos:\n- " + lines.join("\n- "),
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
  if (name === "update_website_layout") return planLayout(ctx.tenant, args);
  if (name === "update_website_sections") return planSections(ctx.tenant, args);
  if (name === "update_website_products") return planProducts(ctx, args);
  if (name === "update_website_photos") return planPhotos(ctx.tenant, args);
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

const PRODUCT_FIELDS = ["salePrice", "sortOrder", "isActive"];

/** The fields of a product a change can touch, as they are now; null means the field isn't there. */
function productState(data) {
  const d = data || {};
  const out = {};
  PRODUCT_FIELDS.forEach((f) => { out[f] = Object.prototype.hasOwnProperty.call(d, f) && d[f] !== undefined ? d[f] : null; });
  return out;
}

async function run(ctx, runPlan) {
  const fs = ctx.db;
  const FieldValue = admin.firestore.FieldValue;
  const versionRef = ctx.tenantRef.collection(VERSIONS).doc();
  const products = ctx.tenantRef.collection("products");
  await fs.runTransaction(async (tx) => {
    // All reads first: the shop, then (for undo) the saved version, then any products being changed.
    const snap = await tx.get(ctx.tenantRef);
    const t = snap.data() || {};
    let v = null;
    if (runPlan.kind === "restore") {
      const vSnap = await tx.get(ctx.tenantRef.collection(VERSIONS).doc(runPlan.versionId));
      if (!vSnap.exists) throw new Error("That version is gone.");
      v = vSnap.data() || {};
    }
    const productIds = runPlan.kind === "restore"
      ? Object.keys(plainObject(v.productsBefore))
      : (runPlan.productOps || []).map((o) => o.id);
    const productNow = {};
    for (const id of productIds) {
      const ps = await tx.get(products.doc(id));
      if (ps.exists) productNow[id] = ps.data() || {};
    }

    let writes;
    const productWrites = [];
    if (runPlan.kind === "restore") {
      writes = {};
      for (const k of CATALOG.historyKeys) {
        if (Object.prototype.hasOwnProperty.call(v.before || {}, k)) writes[k] = v.before[k];
        else if (Object.prototype.hasOwnProperty.call(t, k)) writes[k] = FieldValue.delete();
      }
      for (const [id, was] of Object.entries(plainObject(v.productsBefore))) {
        if (!productNow[id]) continue;
        const upd = {};
        PRODUCT_FIELDS.forEach((f) => { if (f in was) upd[f] = was[f] === null ? FieldValue.delete() : was[f]; });
        productWrites.push([id, upd]);
      }
    } else {
      writes = Object.assign({}, runPlan.set || {});
      // Merge into what's saved now, so edits made in the meantime are kept. null removes a key.
      for (const [field, changes] of Object.entries(runPlan.mapMerge || {})) {
        const map = Object.assign({}, t[field] || {});
        for (const [k, val] of Object.entries(changes)) {
          if (val === null) delete map[k];
          else map[k] = val;
        }
        writes[field] = map;
      }
      for (const [field, prefixes] of Object.entries(runPlan.mapPrefixRemove || {})) {
        const map = Object.assign({}, writes[field] || t[field] || {});
        Object.keys(map).forEach((k) => { if (prefixes.some((p) => k.startsWith(p))) delete map[k]; });
        writes[field] = map;
      }
      if (runPlan.pagePatch) {
        const webPage = Object.assign({}, t.webPage || {});
        const home = Object.assign({ order: [], sections: {} }, webPage.home || {});
        const sections = Object.assign({}, home.sections || {});
        for (const [id, hide] of Object.entries(runPlan.pagePatch.hidden || {})) {
          const entry = Object.assign({}, sections[id] || {});
          if (hide) entry.hidden = true; else delete entry.hidden;
          sections[id] = entry;
        }
        (runPlan.pagePatch.clear || []).forEach((id) => { delete sections[id]; });
        webPage.home = { order: runPlan.pagePatch.order || (Array.isArray(home.order) ? home.order : []), sections };
        writes.webPage = webPage;
      }
      const copySet = runPlan.copySet || {};
      const copyRemove = runPlan.copyRemove || [];
      const prefixes = runPlan.copyRemovePrefix || [];
      if (Object.keys(copySet).length || copyRemove.length || prefixes.length) {
        // Merge into the copy that's saved now, so edits made in the meantime are kept.
        const map = Object.assign({}, t.webCopyOverrides || {});
        Object.keys(map).forEach((k) => { if (prefixes.some((p) => k.startsWith(p))) delete map[k]; });
        Object.assign(map, copySet);
        copyRemove.forEach((k) => { delete map[k]; });
        writes.webCopyOverrides = map;
      }
      for (const op of runPlan.productOps || []) {
        if (!productNow[op.id]) continue;
        const upd = {};
        for (const [f, val] of Object.entries(op.set || {})) upd[f] = val === null ? FieldValue.delete() : val;
        productWrites.push([op.id, upd]);
      }
    }
    const { before, missing } = snapshot(t);
    const productsBefore = {};
    productWrites.forEach(([id]) => { productsBefore[id] = productState(productNow[id]); });
    tx.set(versionRef, Object.assign({
      createdAt: FieldValue.serverTimestamp(),
      by: "ai-assistant",
      byUid: ctx.uid,
      summary: String(runPlan.summary || "Website change").slice(0, 200),
      changed: Object.keys(writes).concat(productWrites.length ? ["products"] : []),
      before,
      missing,
    }, productWrites.length ? { productsBefore } : {}));
    if (Object.keys(writes).length) tx.update(ctx.tenantRef, writes);
    productWrites.forEach(([id, upd]) => { tx.update(products.doc(id), upd); });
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
      "the color palette and colors (with the palettes and accents to choose from), every section's layout and its choices, the home page section list, " +
      "the header, button looks, footer, added sections, text boxes, products, photos, and every text spot with its current wording. " +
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
    name: "update_website_layout",
    title: "Change website layout",
    description:
      "Change how the shop's website is laid out: a section's layout and alignment, which home page sections show and their order, " +
      "the header (name or logo, size, cart icon), button looks (solid, outline, pill, link), and the footer (Get Bookking footer, " +
      "what it shows, social links, extra links). Use the ids and choices from get_website_design; anything else is refused with the valid choices. " +
      "Does not change words, colors, photos, or add sections." + APPROVAL,
    inputSchema: {
      type: "object",
      properties: {
        layouts: {
          type: "array",
          description: "Section layouts and alignment.",
          items: {
            type: "object",
            properties: {
              slot: { type: "string", description: "header, hero, gallery, services, shop, about, team, promo, or footer (only the ones get_website_design lists)." },
              layout: { type: "string", description: "A layout id from get_website_design for that section." },
              align: { type: "string", description: "left, center, or right (sections that list align)." },
            },
            required: ["slot"],
          },
        },
        sections: {
          type: "object",
          description: "Home page sections.",
          properties: {
            hide: { type: "array", items: { type: "string" }, description: "Section ids to hide." },
            show: { type: "array", items: { type: "string" }, description: "Section ids to show again." },
            order: { type: "array", items: { type: "string" }, description: "Section ids top to bottom." },
          },
        },
        header: {
          type: "object",
          properties: {
            brand: { type: "string", description: "name, logo, or both (logo needs an uploaded logo)." },
            logo_size: { type: "number", description: "24 to 96." },
            show_cart: { type: "boolean", description: "Cart icon always in the header (false: only once the visitor has items)." },
          },
        },
        button_looks: {
          type: "array",
          items: {
            type: "object",
            properties: {
              button: { type: "string", description: "A button id from get_website_design." },
              look: { type: "string", description: "solid, outline, pill, or link." },
            },
            required: ["button", "look"],
          },
        },
        footer: {
          type: "object",
          properties: {
            use_shared_footer: { type: "boolean", description: "Use the Get Bookking footer (false keeps the template's own footer)." },
            show_name: { type: "boolean" }, show_nav: { type: "boolean" }, show_social: { type: "boolean" },
            show_contact: { type: "boolean" }, show_hours: { type: "boolean" }, show_book: { type: "boolean" },
            instagram: { type: "string" }, facebook: { type: "string" }, tiktok: { type: "string" },
            links: {
              type: "array",
              description: "Up to " + FOOTER_MAX_LINKS + " extra links, replacing the current ones.",
              items: { type: "object", properties: { label: { type: "string" }, url: { type: "string" } }, required: ["label", "url"] },
            },
          },
        },
        confirm_code: { type: "string", description: "Only after the owner approves the preview." },
      },
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true },
  },
  {
    name: "update_website_sections",
    title: "Add or change sections and text boxes",
    description:
      "Add, edit, or remove sections the owner can add to the home page (a text section, a custom section, questions, policies, or hours and map), " +
      "A custom section is for designed extras: a promo banner, a row of cards (perks, how it works, why choose us), or numbered steps. " +
      "Use the shop's built-in sections for real data (services and prices, hours, FAQ, policies) and never rebuild those as custom sections. " +
      "and put short text boxes at the start or end of any home page section (good for a holiday promo line, a notice, or a note). " +
      "Template sections can't be removed here (hide them with update_website_layout). Use section ids from get_website_design. " +
      "Write in the owner's voice, from facts the owner gave: never invent prices, dates, or offers. Plain text only." + APPROVAL,
    inputSchema: {
      type: "object",
      properties: {
        add: {
          type: "array",
          description: "New sections. Up to " + MAX_ADDED_SECTIONS + " added sections per page.",
          items: {
            type: "object",
            properties: {
              type: { type: "string", description: "text, custom, faq, policies, or hours." },
              title: { type: "string", description: "Section heading." },
              body: { type: "string", description: "For a text section: the words." },
              kicker: { type: "string", description: "Text and custom sections: a small label above the heading (up to 60 characters)." },
              icon: { type: "string", description: "Text and custom sections: " + BLOCK_ICON_NAMES.join(", ") + ", or empty for none." },
              button: {
                type: "object",
                description: "Text and custom sections: a button. link is book, shop, gallery, about, team, home, or a web address.",
                properties: { label: { type: "string" }, link: { type: "string" } },
              },
                            layout: { type: "string", description: "Custom sections: " + CUSTOM_LAYOUTS.join(", ") + ". column = words stacked; banner = big centered promo; cards = a row of cards (needs pieces); steps = numbered steps (needs pieces). Default column." },
              columns: { type: "number", description: "Custom cards: 2, 3, or 4 across on a wide screen (phones show one)." },
              pieces: {
                type: "array",
                description: "Custom cards or steps: 1 to " + MAX_BLOCK_ITEMS + " pieces. Replaces the current pieces when editing.",
                items: { type: "object", properties: { title: { type: "string" }, text: { type: "string" }, icon: { type: "string", description: "Cards only. " + BLOCK_ICON_NAMES.join(", ") + ", or empty." } }, required: ["title"] },
              },
              corners: { type: "string", description: "Custom sections: square, soft, or round corners on cards and buttons." },
              spacing: { type: "string", description: "Custom sections: tight, normal, or roomy space above and below." },
              align: { type: "string", description: "Text and custom sections: left or center. Default follows the template (banners are centered)." },
background: { type: "string", description: "Section background color as #RRGGBB." },
              gradient: {
                type: "object",
                description: "Instead of a plain background: a gradient from one color to another, or a fade (fade: true) that melts into the page.",
                properties: {
                  from: { type: "string", description: "#RRGGBB." },
                  to: { type: "string", description: "#RRGGBB. Leave out when fade is true." },
                  fade: { type: "boolean", description: "Fade the from color out to transparent." },
                  direction: { type: "string", description: "Where the color flows to: down, up, left, right, down-right, down-left, up-right, up-left, or glow (a round glow from the center). Default down (From at the top, To at the bottom)." },
                },
              },
              text_color: { type: "string", description: "Section text color as #RRGGBB." },
              accent_color: { type: "string", description: "Text and custom sections: button, icon, and step-number color as #RRGGBB." },
              items: {
                type: "array",
                description: "For faq or policies: 1 to " + MAX_BLOCK_ITEMS + " items.",
                items: { type: "object", properties: { question: { type: "string" }, answer: { type: "string" } }, required: ["question", "answer"] },
              },
              after: { type: "string", description: "Section id to place it after. Default: the end of the page." },
            },
            required: ["type"],
          },
        },
        edit: {
          type: "array",
          description: "Change the words of an added section.",
          items: {
            type: "object",
            properties: {
              section: { type: "string", description: "An added section id (starts with blk-)." },
              title: { type: "string" },
              body: { type: "string" },
              kicker: { type: "string" },
              icon: { type: "string" },
              button: { type: "object", properties: { label: { type: "string" }, link: { type: "string" } } },
              layout: { type: "string" },
              columns: { type: "number" },
              pieces: { type: "array", description: "Custom cards or steps. Replaces the current pieces.", items: { type: "object", properties: { title: { type: "string" }, text: { type: "string" }, icon: { type: "string" } }, required: ["title"] } },
              corners: { type: "string" },
              spacing: { type: "string" },
              align: { type: "string" },
              background: { type: "string" },
              gradient: { type: "object", properties: { from: { type: "string" }, to: { type: "string" }, fade: { type: "boolean" }, direction: { type: "string" } } },
              text_color: { type: "string" },
              accent_color: { type: "string" },
              items: { type: "array", description: "Replaces the questions or policies.", items: { type: "object", properties: { question: { type: "string" }, answer: { type: "string" } } } },
            },
            required: ["section"],
          },
        },
        remove: { type: "array", items: { type: "string" }, description: "Added section ids to remove, with their words and text boxes." },
        text_boxes: {
          type: "object",
          properties: {
            add: {
              type: "array",
              description: "Up to " + MAX_TEXT_BOXES + " text boxes in total.",
              items: {
                type: "object",
                properties: {
                  section: { type: "string", description: "A home page section id." },
                  at: { type: "string", description: "start or end of that section (default end)." },
                  text: { type: "string" },
                  align: { type: "string", description: "left, center, or right (default follows the text above)." },
                },
                required: ["section", "text"],
              },
            },
            edit: { type: "array", items: { type: "object", properties: { id: { type: "string" }, text: { type: "string" }, align: { type: "string" } }, required: ["id"] } },
            remove: { type: "array", items: { type: "string" }, description: "Text box ids." },
          },
        },
        confirm_code: { type: "string", description: "Only after the owner approves the preview." },
      },
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true },
  },
  {
    name: "update_website_products",
    title: "Change shop products",
    description:
      "Set or end a sale price, show or hide a product, and change the order products appear in the shop. " +
      "Use product ids or exact names from get_website_design. A sale price must be lower than the regular price. " +
      "Adding products, prices, photos, and shipping details are done in the Get Bookking app." + APPROVAL,
    inputSchema: {
      type: "object",
      properties: {
        changes: {
          type: "array",
          items: {
            type: "object",
            properties: {
              product: { type: "string", description: "Product id or exact name." },
              sale_price: { type: ["number", "null"], description: "The sale price, or null to end the sale." },
              visible: { type: "boolean", description: "Show or hide on the website." },
            },
            required: ["product"],
          },
        },
        order: { type: "array", items: { type: "string" }, description: "Products first to last (ids or exact names). Products left out follow in their current order." },
        confirm_code: { type: "string", description: "Only after the owner approves the preview." },
      },
    },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true },
  },
  {
    name: "update_website_photos",
    title: "Rearrange website photos",
    description:
      "Change the order of the featured work photos and the gallery photos already on the website, move a photo from one list to the other, " +
      "or take a photo off the site. Refs like featured:1 and gallery:3 come from get_website_design (you can't see the images, so go by the owner's " +
      "position or file name). New photos can't be uploaded from here. Send the full new list for each list you change." + APPROVAL,
    inputSchema: {
      type: "object",
      properties: {
        featured: { type: "array", items: { type: "string" }, description: "The featured work photos, in order, as refs." },
        gallery: { type: "array", items: { type: "string" }, description: "The gallery photos, in order, as refs." },
        remove: { type: "array", items: { type: "string" }, description: "Refs to take off the site (the files stay saved)." },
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
  _test: { familyOf, textSpotsFor, planText, planStyle, planLayout, planSections, planPhotos, templateColorUpdates, cleanText, CATALOG },
};
