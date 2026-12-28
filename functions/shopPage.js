/**
 * Shop pages that already say what they are.
 *
 * Every shop address (Hosting rewrite `**` → shopPage) used to get the same empty page ("Loading…",
 * title "Book an appointment") and a script drew everything. Google runs scripts; link previews
 * (iMessage, Instagram, Facebook) and most AI crawlers do not. This function sends the same page
 * with the shop's title, description, preview tags, business details for Google (JSON-LD) and a
 * plain-text copy of the content already in place. The script then replaces it, exactly as before.
 *
 * Also serves /{slug}/sitemap.xml and /{slug}/robots.txt (the tenant proxy sends both here).
 *
 * Anything unexpected → the unchanged page. A shop must never break because of this.
 */
"use strict";

const fs = require("fs");
const path = require("path");
const functions = require("firebase-functions");
const admin = require("firebase-admin");

const SHELL_FILE = path.join(__dirname, "siteShell.html");
const TENANT_DOMAIN = "getbookking.com";
const SLUG_RE = /^[a-z0-9][a-z0-9-]{0,62}$/;
// First path segment values that are never a shop.
const NOT_A_SHOP = new Set(["join", "pay", "js", "css", "fonts", "assets", "marketing", "favicon.ico", "robots.txt", "sitemap.xml", "index.html"]);

function esc(s) {
  return String(s == null ? "" : s)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function clean(s, max) {
  const t = String(s == null ? "" : s).replace(/\s+/g, " ").trim();
  return max && t.length > max ? t.slice(0, max - 1).trimEnd() + "…" : t;
}

/** JSON for a <script type="application/ld+json">: no "</script>" or HTML comment can end it early. */
function jsonLd(obj) {
  return JSON.stringify(obj).replace(/</g, "\\u003c").replace(/>/g, "\\u003e").replace(/&/g, "\\u0026");
}

function httpsUrl(u) {
  const s = String(u || "").trim();
  return /^https:\/\//i.test(s) ? s : "";
}

/* ── Which shop, which page ── */

/** "/testjilian/gallery" → { slug: "testjilian", parts: ["gallery"] }; null when not a shop path. */
function parseShopPath(reqPath) {
  const segs = String(reqPath || "").split("?")[0].split("/").filter(Boolean);
  if (!segs.length) return null;
  const slug = decodeURIComponent(segs[0]).toLowerCase();
  if (!SLUG_RE.test(slug) || NOT_A_SHOP.has(slug)) return null;
  return { slug, parts: segs.slice(1).map((p) => p.toLowerCase()) };
}

/* ── What the shop shows ── */

function isTeamSite(site) {
  return String(site.subscriptionPlan || "").toLowerCase().indexOf("team") !== -1;
}

function hasGalleryPhotos(site) {
  return (Array.isArray(site.galleryImages) ? site.galleryImages : []).some((u) => clean(u, 2000));
}

/** `opts.hasProducts` is false only when we looked and the shop has no products. */
function pageEnabled(site, page, opts) {
  switch (page) {
    case "book": return site.showBookPage !== false;
    // A page with nothing on it is hidden from visitors. Team shops also pull photos from artist
    // portfolios, which are not read here, so they keep the owner's setting.
    case "gallery": return site.showGalleryPage !== false && (isTeamSite(site) || hasGalleryPhotos(site));
    case "about": return site.showAboutPage !== false;
    case "team": return isTeamSite(site) && site.showTeamPage !== false;
    case "shop": return site.shopEnabled === true && !(opts && opts.hasProducts === false);
    default: return true;
  }
}

const SITEMAP_PAGES = ["home", "book", "gallery", "about", "team", "shop"];

function canonicalOrigin(site, slug) {
  const d = String(site.canonicalDomain || "").trim().toLowerCase();
  return "https://" + (/^[a-z0-9.-]+\.[a-z]{2,}$/.test(d) ? d : slug + "." + TENANT_DOMAIN);
}

function pageUrl(origin, page) {
  return origin + (page === "home" ? "/" : "/" + page);
}

/** The name the site shows: the website name override when the owner set one, else displayName / businessName. */
function shopName(site) {
  const copy = site.webCopyOverrides && typeof site.webCopyOverrides === "object" ? site.webCopyOverrides : {};
  const over = Object.prototype.hasOwnProperty.call(copy, "wc.site.displayName") ? clean(copy["wc.site.displayName"], 120) : "";
  return over || clean(site.displayName || site.businessName, 120);
}

function pageTitle(site) {
  return clean(site.seoTitle, 120) || shopName(site) || "Book an appointment";
}

function pageDescription(site, services) {
  const own = clean(site.seoDescription, 300);
  if (own) return own;
  const tag = clean(site.tagline || site.heroTagline || site.bladeHeroTagline || site.luxeHeroTagline, 160);
  if (tag) return tag;
  const name = shopName(site);
  if (!name) return "";
  const names = services.slice(0, 3).map((s) => clean(s.name, 40)).filter(Boolean);
  return names.length
    ? "Book " + names.join(", ") + " online at " + name + "."
    : "Book an appointment online at " + name + ".";
}

function minutesText(m) {
  const h = Math.floor(m / 60);
  const min = m % 60;
  const hh = h % 12 === 0 ? 12 : h % 12;
  return hh + (min ? ":" + String(min).padStart(2, "0") : "") + " " + (h < 12 ? "AM" : "PM");
}

function hhmm(m) {
  return String(Math.floor(m / 60) % 24).padStart(2, "0") + ":" + String(m % 60).padStart(2, "0");
}

const DAY_KEYS = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"];
const DAY_NAMES = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];

/** Same reading of `businessHoursWeekly` as the site script: [{ day, closed, ranges:[{open,close}] }]. */
function weeklyHours(site) {
  const w = site.businessHoursWeekly;
  if (!w || typeof w !== "object" || !Object.keys(w).length) return null;
  const num = (v) => {
    const n = typeof v === "number" ? v : parseInt(String(v), 10);
    return Number.isFinite(n) ? Math.max(0, Math.min(Math.floor(n), 24 * 60 - 1)) : 0;
  };
  return DAY_KEYS.map((k, i) => {
    const d = w[k];
    let ranges = d && Array.isArray(d.ranges) ? d.ranges : [];
    if (d && !ranges.length && d.openMin != null && d.closeMin != null) ranges = [{ openMin: d.openMin, closeMin: d.closeMin }];
    const list = ranges
      .map((r) => ({ open: num(r.openMin != null ? r.openMin : r.startMin), close: num(r.closeMin != null ? r.closeMin : r.endMin) }))
      .filter((r) => r.close > r.open);
    return { day: DAY_NAMES[i], closed: !d || d.closed === true || !list.length, ranges: list };
  });
}

function showHours(site) {
  return site.showBusinessHoursOnPage !== false;
}

function showContact(site) {
  return site.showContactOnPage !== false;
}

function streetAddress(site) {
  const street = clean(site.contactAddress, 200);
  const suite = clean(site.contactAddressSuite, 60);
  if (street || suite) return [street, suite].filter(Boolean).join(", ");
  return clean(site.address, 240);
}

/** "123 Main St, Franklin, TN 37064" → parts when it looks like that, else the whole text as the street. */
function addressParts(text) {
  const m = /^(.*?),\s*([^,]+),\s*([A-Za-z]{2})\.?\s*(\d{5}(?:-\d{4})?)?\s*(?:,?\s*(?:USA|US|United States))?$/.exec(text);
  if (!m) return { streetAddress: text };
  const out = { streetAddress: m[1], addressLocality: m[2], addressRegion: m[3].toUpperCase(), addressCountry: "US" };
  if (m[4]) out.postalCode = m[4];
  return out;
}

const SCHEMA_TYPE = { hair: "HairSalon", barber: "HairSalon", nails: "NailSalon", tattoos: "TattooParlor" };

/** "$15–$85" from the lowest and highest service price; "" when no service has a price. */
function priceRange(services) {
  const prices = services.map((s) => s.price).filter((p) => typeof p === "number" && Number.isFinite(p) && p > 0);
  if (!prices.length) return "";
  const fmt = (n) => "$" + (Number.isInteger(n) ? n : n.toFixed(2));
  const lo = Math.min.apply(null, prices);
  const hi = Math.max.apply(null, prices);
  return lo === hi ? fmt(lo) : fmt(lo) + "–" + fmt(hi);
}

function serviceLine(s) {
  const bits = [];
  if (typeof s.price === "number" && s.price > 0) bits.push("$" + (Number.isInteger(s.price) ? s.price : s.price.toFixed(2)));
  if (s.durationMinutes) bits.push(s.durationMinutes + " min");
  return bits.join(" · ");
}

/** Text blocks the owner (or the AI assistant) added to the home page and has not hidden. */
function homeBlocks(site) {
  const blocks = site.webBlocks && typeof site.webBlocks === "object" ? site.webBlocks : {};
  const copy = site.webCopyOverrides && typeof site.webCopyOverrides === "object" ? site.webCopyOverrides : {};
  const saved = (site.webPage && site.webPage.home && site.webPage.home.sections) || {};
  const order = (site.webPage && site.webPage.home && Array.isArray(site.webPage.home.order) && site.webPage.home.order) || [];
  const ids = Object.keys(blocks).filter((id) => blocks[id] && (blocks[id].page || "home") === "home" && !(saved[id] && saved[id].hidden === true));
  ids.sort((a, b) => {
    const ia = order.indexOf(a);
    const ib = order.indexOf(b);
    return (ia < 0 ? 1e6 : ia) - (ib < 0 ? 1e6 : ib);
  });
  const get = (id, k) => clean(copy["wc.block." + id + "." + k], 600);
  return ids
    .map((id) => {
      const b = blocks[id];
      const pieces = [];
      if (b.type === "custom") {
        const n = Math.min(Number(b.count) || 0, 12);
        for (let i = 1; i <= n; i += 1) {
          const t = get(id, "t" + i);
          const x = get(id, "b" + i);
          if (t || x) pieces.push({ title: t, text: x });
        }
      }
      return { title: get(id, "title"), text: get(id, "body"), pieces };
    })
    .filter((b) => b.title || b.text || b.pieces.length);
}

/* ── The head and the body text ── */

function buildHead({ site, slug, services, parts, hasProducts }) {
  const origin = canonicalOrigin(site, slug);
  const page = parts[0] && SITEMAP_PAGES.indexOf(parts[0]) !== -1 ? parts[0] : "home";
  const url = pageUrl(origin, page);
  const title = pageTitle(site);
  const desc = pageDescription(site, services);
  const image = httpsUrl(site.heroImageUrl) || httpsUrl(site.logoUrl);
  const hide =
    site.isActive === false ||
    (page !== "home" && !pageEnabled(site, page, { hasProducts })) ||
    parts.some((p) => ["checkout", "confirmation", "confirm", "pay", "balance"].indexOf(p) !== -1);

  const tags = ["<title>" + esc(title) + "</title>"];
  if (desc) tags.push('<meta name="description" content="' + esc(desc) + '">');
  tags.push('<link rel="canonical" href="' + esc(url) + '">');
  if (hide) tags.push('<meta name="robots" content="noindex">');
  tags.push('<meta property="og:type" content="website">');
  tags.push('<meta property="og:site_name" content="' + esc(shopName(site) || title) + '">');
  tags.push('<meta property="og:title" content="' + esc(title) + '">');
  if (desc) tags.push('<meta property="og:description" content="' + esc(desc) + '">');
  tags.push('<meta property="og:url" content="' + esc(url) + '">');
  if (image) tags.push('<meta property="og:image" content="' + esc(image) + '">');
  tags.push('<meta name="twitter:card" content="' + (image ? "summary_large_image" : "summary") + '">');
  tags.push('<meta name="twitter:title" content="' + esc(title) + '">');
  if (desc) tags.push('<meta name="twitter:description" content="' + esc(desc) + '">');
  if (image) tags.push('<meta name="twitter:image" content="' + esc(image) + '">');

  if (!hide) {
    const ld = businessJsonLd({ site, slug, services, origin });
    if (ld) tags.push('<script type="application/ld+json">' + jsonLd(ld) + "</script>");
  }
  return tags.join("\n  ");
}

function businessJsonLd({ site, slug, services, origin }) {
  const name = shopName(site);
  if (!name) return null;
  const ld = {
    "@context": "https://schema.org",
    "@type": SCHEMA_TYPE[site.industry] || "LocalBusiness",
    name,
    url: origin + "/",
  };
  const desc = clean(site.seoDescription || site.tagline, 300);
  if (desc) ld.description = desc;
  const image = httpsUrl(site.heroImageUrl) || httpsUrl(site.logoUrl);
  if (image) ld.image = image;
  if (httpsUrl(site.logoUrl)) ld.logo = httpsUrl(site.logoUrl);
  if (showContact(site)) {
    if (clean(site.contactPhone, 40)) ld.telephone = clean(site.contactPhone, 40);
    if (clean(site.contactEmail, 120)) ld.email = clean(site.contactEmail, 120);
  }
  const addr = streetAddress(site);
  if (addr) ld.address = Object.assign({ "@type": "PostalAddress" }, addressParts(addr));
  const lat = Number(site.mapEmbedLat);
  const lng = Number(site.mapEmbedLng);
  if (Number.isFinite(lat) && Number.isFinite(lng) && (lat || lng)) {
    ld.geo = { "@type": "GeoCoordinates", latitude: lat, longitude: lng };
  }
  const hours = showHours(site) ? weeklyHours(site) : null;
  if (hours) {
    const spec = [];
    hours.forEach((d) => {
      d.ranges.forEach((r) => spec.push({ "@type": "OpeningHoursSpecification", dayOfWeek: d.day, opens: hhmm(r.open), closes: hhmm(r.close) }));
    });
    if (spec.length) ld.openingHoursSpecification = spec;
  }
  const ig = clean(site.instagramHandle, 60).replace(/^@/, "");
  if (/^[A-Za-z0-9._]+$/.test(ig)) ld.sameAs = ["https://www.instagram.com/" + ig];
  const range = priceRange(services);
  if (range) ld.priceRange = range;
  const list = services.slice(0, 40);
  if (list.length) {
    ld.hasOfferCatalog = {
      "@type": "OfferCatalog",
      name: "Services",
      itemListElement: list.map((s) => {
        const item = { "@type": "Offer", itemOffered: { "@type": "Service", name: clean(s.name, 120) } };
        if (clean(s.description, 300)) item.itemOffered.description = clean(s.description, 300);
        if (typeof s.price === "number" && s.price > 0) {
          item.price = String(Number.isInteger(s.price) ? s.price : s.price.toFixed(2));
          item.priceCurrency = "USD";
        }
        return item;
      }),
    };
  }
  return ld;
}

/** The text a crawler can read. Replaced by the real page the moment the script runs. */
function buildStaticText({ site, services }) {
  const out = [];
  const name = shopName(site);
  if (name) out.push("<h1>" + esc(name) + "</h1>");
  const tag = clean(site.tagline || site.heroTagline || site.bladeHeroTagline || site.luxeHeroTagline, 300);
  if (tag) out.push("<p>" + esc(tag) + "</p>");
  const about = clean(site.aboutText, 1500);
  if (about) out.push("<p>" + esc(about) + "</p>");

  homeBlocks(site).forEach((b) => {
    if (b.title) out.push("<h2>" + esc(b.title) + "</h2>");
    if (b.text) out.push("<p>" + esc(b.text) + "</p>");
    b.pieces.forEach((p) => {
      if (p.title) out.push("<h3>" + esc(p.title) + "</h3>");
      if (p.text) out.push("<p>" + esc(p.text) + "</p>");
    });
  });

  if (services.length) {
    out.push("<h2>Services</h2><ul>");
    services.slice(0, 40).forEach((s) => {
      const line = serviceLine(s);
      out.push("<li>" + esc(clean(s.name, 120)) + (line ? " — " + esc(line) : "") + (clean(s.description, 300) ? ": " + esc(clean(s.description, 300)) : "") + "</li>");
    });
    out.push("</ul>");
  }

  const addr = streetAddress(site);
  const hours = showHours(site) ? weeklyHours(site) : null;
  const contact = [];
  if (addr) contact.push("<p>Address: " + esc(addr) + "</p>");
  if (showContact(site)) {
    if (clean(site.contactPhone, 40)) contact.push("<p>Phone: " + esc(clean(site.contactPhone, 40)) + "</p>");
    if (clean(site.contactEmail, 120)) contact.push("<p>Email: " + esc(clean(site.contactEmail, 120)) + "</p>");
  }
  if (contact.length) out.push("<h2>Contact</h2>" + contact.join(""));
  if (hours) {
    out.push("<h2>Hours</h2><ul>");
    hours.forEach((d) => {
      out.push("<li>" + esc(d.day) + ": " + (d.closed ? "Closed" : d.ranges.map((r) => minutesText(r.open) + " – " + minutesText(r.close)).join(", ")) + "</li>");
    });
    out.push("</ul>");
  }
  if (!out.length) return "";
  // Off-screen, not display:none, so it reads as the same content the real page shows.
  return '<div id="bk-seo-static" style="position:absolute;left:-9999px;top:0;width:1px;height:1px;overflow:hidden">' + out.join("") + "</div>";
}

/* ── Putting it together ── */

/** The shell with this shop's head and text. Returns the shell unchanged if anything is missing. */
function renderShopPage({ shell, slug, site, services, parts, hasProducts }) {
  if (!shell || !site) return shell;
  try {
    const head = buildHead({ site, slug, services: services || [], parts: parts || [], hasProducts });
    const text = buildStaticText({ site, services: services || [] });
    let html = shell.replace(/<title>[^<]*<\/title>/, () => head);
    if (html === shell) return shell;
    if (text) {
      const next = html.replace(/(<div id="root">)/, (m) => m + text);
      if (next !== html) html = next;
    }
    return html;
  } catch (err) {
    console.error("shopPage render failed", slug, err && err.message);
    return shell;
  }
}

function buildSitemap({ site, slug, hasProducts }) {
  const origin = canonicalOrigin(site, slug);
  const stamp = site.updatedAt && typeof site.updatedAt.toDate === "function" ? site.updatedAt.toDate() : null;
  const lastmod = stamp && !isNaN(stamp.getTime()) ? "<lastmod>" + stamp.toISOString().slice(0, 10) + "</lastmod>" : "";
  const urls = SITEMAP_PAGES.filter((p) => pageEnabled(site, p, { hasProducts })).map(
    (p) => "  <url><loc>" + esc(pageUrl(origin, p)) + "</loc>" + lastmod + "</url>"
  );
  return '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' + urls.join("\n") + "\n</urlset>\n";
}

function buildRobots({ site, slug }) {
  const origin = canonicalOrigin(site, slug);
  if (site.isActive === false) return "User-agent: *\nDisallow: /\n";
  return "User-agent: *\nAllow: /\n\nSitemap: " + origin + "/sitemap.xml\n";
}

/* ── Reading the shop ── */

let shellCache = null;
function readShell() {
  if (!shellCache) shellCache = fs.readFileSync(SHELL_FILE, "utf8");
  return shellCache;
}

async function loadShop(slug) {
  const db = admin.firestore();
  const snap = await db.collection("publicSites").doc(slug).get();
  if (!snap.exists) return null;
  const site = snap.data() || {};
  const tid = String(site.tenantId || "");
  let services = [];
  if (tid) {
    const svc = await db.collection("tenants").doc(tid).collection("services").get();
    services = svc.docs
      .filter((d) => d.data().isActive !== false)
      .map((d) => {
        const x = d.data();
        const price = typeof x.price === "number" ? x.price : parseFloat(String(x.price));
        const dur = typeof x.durationMinutes === "number" ? x.durationMinutes : parseInt(String(x.durationMinutes), 10);
        return {
          name: x.name,
          description: x.description,
          price: Number.isFinite(price) ? price : null,
          durationMinutes: Number.isFinite(dur) && dur > 0 ? Math.round(dur) : null,
          sortOrder: typeof x.sortOrder === "number" ? x.sortOrder : 1e9,
        };
      })
      .filter((s) => clean(s.name))
      .sort((a, b) => a.sortOrder - b.sortOrder);
  }
  // Only looked up for shops with the shop page on, so other shops cost no extra read.
  let hasProducts;
  if (tid && site.shopEnabled === true) {
    try {
      const prod = await db.collection("tenants").doc(tid).collection("products").limit(25).get();
      hasProducts = prod.docs.some((d) => d.data().isActive !== false);
    } catch (err) {
      hasProducts = undefined;
    }
  }
  return { site, services, hasProducts };
}

function registerShopPage(exportsObj) {
  exportsObj.shopPage = functions.https.onRequest(async (req, res) => {
    let shell = "";
    try {
      shell = readShell();
    } catch (err) {
      console.error("shopPage: shell missing", err && err.message);
      res.status(500).send("Unavailable");
      return;
    }
    const send = (html) => {
      res.set("Content-Type", "text/html; charset=utf-8");
      // Short edge cache so a busy shop does not read Firestore on every visit.
      res.set("Cache-Control", "public, max-age=0, s-maxage=300");
      res.status(200).send(html);
    };
    try {
      const target = parseShopPath(req.path);
      if (!target) return send(shell);
      const last = target.parts[target.parts.length - 1] || "";
      const wantsSitemap = target.parts.length === 1 && last === "sitemap.xml";
      const wantsRobots = target.parts.length === 1 && last === "robots.txt";
      const shop = await loadShop(target.slug);
      if (wantsSitemap || wantsRobots) {
        if (!shop) {
          res.status(404).type("text/plain").send("Not found");
          return;
        }
        res.set("Cache-Control", "public, max-age=0, s-maxage=3600");
        res.status(200);
        if (wantsSitemap) res.type("application/xml").send(buildSitemap({ site: shop.site, slug: target.slug, hasProducts: shop.hasProducts }));
        else res.type("text/plain").send(buildRobots({ site: shop.site, slug: target.slug }));
        return;
      }
      if (!shop) return send(shell);
      return send(renderShopPage({ shell, slug: target.slug, site: shop.site, services: shop.services, parts: target.parts, hasProducts: shop.hasProducts }));
    } catch (err) {
      console.error("shopPage failed; serving the plain page", err && err.message);
      send(shell);
    }
  });
}

module.exports = {
  registerShopPage,
  _test: { parseShopPath, renderShopPage, buildSitemap, buildRobots, buildHead, buildStaticText, weeklyHours, addressParts, jsonLd, priceRange },
};
