/**
 * Shop pages that carry their own title, text and business details.
 *   cd functions && node --test shopPage.test.js
 */
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const path = require("path");
const { _test } = require("./shopPage");

const shell = fs.readFileSync(path.join(__dirname, "siteShell.html"), "utf8");

const site = {
  tenantId: "t1",
  displayName: "Junior's Chair",
  seoTitle: "Junior's Chair | Barbershop in Franklin, TN",
  seoDescription: "Book a haircut, skin fade, beard trim or hot towel shave at Junior's Chair in Franklin, TN.",
  industry: "barber",
  tagline: "Sharp cuts. No wait.",
  heroImageUrl: "https://example.com/hero.jpg",
  contactAddress: "123 Main St, Franklin, TN 37064",
  contactPhone: "(615) 500-1337",
  showContactOnPage: true,
  isActive: true,
  businessHoursWeekly: {
    mon: { closed: true },
    tue: { ranges: [{ openMin: 540, closeMin: 1020 }] },
    wed: { ranges: [{ openMin: 540, closeMin: 1020 }] },
  },
  webBlocks: { "blk-a": { type: "custom", page: "home", layout: "cards", count: 2 }, "blk-b": { type: "text", page: "home" } },
  webCopyOverrides: {
    "wc.block.blk-a.title": "How it works",
    "wc.block.blk-a.t1": "Book online",
    "wc.block.blk-a.b1": "Pick a time.",
    "wc.block.blk-a.t2": "Show up",
    "wc.block.blk-b.title": "Hidden note",
    "wc.block.blk-b.body": "Do not show me",
  },
  webPage: { home: { sections: { "blk-b": { hidden: true } } } },
};
const services = [
  { name: "Skin fade", price: 35, durationMinutes: 45, description: "", sortOrder: 1 },
  { name: "Beard trim", price: 15.5, durationMinutes: null, description: "Clean lines", sortOrder: 2 },
];

test("a shop's page carries its title, preview tags, text and business details", () => {
  const html = _test.renderShopPage({ shell, slug: "testjilian", site, services, parts: [] });
  assert.match(html, /<title>Junior's Chair \| Barbershop in Franklin, TN<\/title>/);
  assert.match(html, /<meta name="description" content="Book a haircut/);
  assert.match(html, /<link rel="canonical" href="https:\/\/testjilian\.getbookking\.com\/">/);
  assert.match(html, /og:image" content="https:\/\/example\.com\/hero\.jpg"/);
  assert.match(html, /<h1>Junior's Chair<\/h1>/);
  assert.match(html, /Skin fade — \$35 · 45 min/);
  assert.match(html, /Beard trim — \$15\.50/);
  assert.match(html, /Tuesday: 9 AM – 5 PM/);
  assert.match(html, /Monday: Closed/);
  assert.match(html, /How it works/);
  assert.match(html, /Book online/);
  assert.doesNotMatch(html, /Do not show me/);
  assert.doesNotMatch(html, /Book an appointment<\/title>/);
  // Still the same page: the script tag and the root are there.
  assert.match(html, /<script src="\/js\/site\.js/);
  assert.match(html, /<div id="root"><div id="bk-seo-static"/);
});

test("the business details are valid JSON and cannot close their own script tag", () => {
  const evil = Object.assign({}, site, { displayName: 'x</script><script>alert(1)</script>', seoTitle: "" });
  const html = _test.renderShopPage({ shell, slug: "testjilian", site: evil, services, parts: [] });
  const m = /<script type="application\/ld\+json">([\s\S]*?)<\/script>/.exec(html);
  assert.ok(m);
  const ld = JSON.parse(m[1]);
  assert.equal(ld["@type"], "HairSalon");
  assert.equal(ld.name, 'x</script><script>alert(1)</script>');
  assert.doesNotMatch(html, /<script>alert\(1\)/);
  assert.doesNotMatch(html, /<h1>x<\/script>/);
});

test("business details: address parts, hours and prices", () => {
  const html = _test.renderShopPage({ shell, slug: "testjilian", site, services, parts: [] });
  const ld = JSON.parse(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/.exec(html)[1]);
  assert.deepEqual(ld.address, { "@type": "PostalAddress", streetAddress: "123 Main St", addressLocality: "Franklin", addressRegion: "TN", addressCountry: "US", postalCode: "37064" });
  assert.equal(ld.telephone, "(615) 500-1337");
  assert.equal(ld.openingHoursSpecification.length, 2);
  assert.deepEqual(ld.openingHoursSpecification[0], { "@type": "OpeningHoursSpecification", dayOfWeek: "Tuesday", opens: "09:00", closes: "17:00" });
  assert.equal(ld.hasOfferCatalog.itemListElement[0].price, "35");
  assert.equal(ld.hasOfferCatalog.itemListElement[1].price, "15.50");
});

test("private things stay private: hidden contact, hidden hours", () => {
  const quiet = Object.assign({}, site, { showContactOnPage: false, showBusinessHoursOnPage: false });
  const html = _test.renderShopPage({ shell, slug: "testjilian", site: quiet, services, parts: [] });
  assert.doesNotMatch(html, /500-1337/);
  assert.doesNotMatch(html, /Tuesday/);
  assert.doesNotMatch(html, /openingHoursSpecification/);
});

test("with no title or description saved, the shop name and services stand in", () => {
  const bare = { tenantId: "t", displayName: "Bare Shop", isActive: true };
  const html = _test.renderShopPage({ shell, slug: "bare", site: bare, services, parts: [] });
  assert.match(html, /<title>Bare Shop<\/title>/);
  assert.match(html, /content="Book Skin fade, Beard trim online at Bare Shop\."/);
});

test("a custom domain is the address search engines are told about", () => {
  const html = _test.renderShopPage({ shell, slug: "x", site: Object.assign({}, site, { canonicalDomain: "www.juniors.com" }), services, parts: ["gallery"] });
  assert.match(html, /rel="canonical" href="https:\/\/www\.juniors\.com\/gallery"/);
});

test("closed shops and checkout pages are kept out of search", () => {
  const closed = _test.renderShopPage({ shell, slug: "x", site: Object.assign({}, site, { isActive: false }), services, parts: [] });
  assert.match(closed, /name="robots" content="noindex"/);
  assert.doesNotMatch(closed, /ld\+json/);
  const checkout = _test.renderShopPage({ shell, slug: "x", site, services, parts: ["shop", "checkout"] });
  assert.match(checkout, /name="robots" content="noindex"/);
});

test("any problem hands back the plain page", () => {
  assert.equal(_test.renderShopPage({ shell, slug: "x", site: null, services: [], parts: [] }), shell);
  assert.equal(_test.renderShopPage({ shell: "<html>no title</html>", slug: "x", site, services, parts: [] }), "<html>no title</html>");
  assert.equal(_test.renderShopPage({ shell, slug: "x", site: { get displayName() { throw new Error("boom"); } }, services, parts: [] }), shell);
});

test("sitemap lists only the pages the shop has on, and robots.txt points to it", () => {
  const xml = _test.buildSitemap({ site: Object.assign({}, site, { showGalleryPage: false, shopEnabled: true }), slug: "testjilian" });
  assert.match(xml, /<loc>https:\/\/testjilian\.getbookking\.com\/<\/loc>/);
  assert.match(xml, /<loc>https:\/\/testjilian\.getbookking\.com\/book<\/loc>/);
  assert.match(xml, /<loc>https:\/\/testjilian\.getbookking\.com\/shop<\/loc>/);
  assert.doesNotMatch(xml, /gallery/);
  assert.doesNotMatch(xml, /\/team</);
  assert.match(_test.buildRobots({ site, slug: "testjilian" }), /Sitemap: https:\/\/testjilian\.getbookking\.com\/sitemap\.xml/);
  assert.match(_test.buildRobots({ site: { isActive: false }, slug: "x" }), /Disallow: \//);
});

test("only real shop addresses are looked up", () => {
  assert.deepEqual(_test.parseShopPath("/testjilian/gallery"), { slug: "testjilian", parts: ["gallery"] });
  assert.deepEqual(_test.parseShopPath("/TestJilian"), { slug: "testjilian", parts: [] });
  assert.equal(_test.parseShopPath("/"), null);
  assert.equal(_test.parseShopPath("/js/site.js"), null);
  assert.equal(_test.parseShopPath("/join"), null);
  assert.equal(_test.parseShopPath("/bad slug/x"), null);
});

test("the website name the owner set is the name used, like on the page itself", () => {
  const renamed = Object.assign({}, site, { seoTitle: "", displayName: "Test Jilian", webCopyOverrides: Object.assign({}, site.webCopyOverrides, { "wc.site.displayName": "Junior's Chair" }) });
  const html = _test.renderShopPage({ shell, slug: "testjilian", site: renamed, services, parts: [] });
  assert.match(html, /<title>Junior's Chair<\/title>/);
  assert.match(html, /<h1>Junior's Chair<\/h1>/);
  assert.match(html, /"name":"Junior's Chair"/);
});

test("price range comes from the service prices, and is left out with none", () => {
  assert.equal(_test.priceRange(services), "$15.50–$35");
  assert.equal(_test.priceRange([{ price: 40 }, { price: 40 }]), "$40");
  assert.equal(_test.priceRange([{ price: null }, { name: "x" }]), "");
  const html = _test.renderShopPage({ shell, slug: "testjilian", site, services, parts: [] });
  assert.equal(JSON.parse(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/.exec(html)[1]).priceRange, "$15.50–$35");
  const none = _test.renderShopPage({ shell, slug: "testjilian", site, services: [{ name: "Cut", price: null }], parts: [] });
  assert.doesNotMatch(none, /priceRange/);
});

test("empty gallery and empty shop pages are left out of the sitemap and marked noindex", () => {
  const base = { displayName: "Juniors", showGalleryPage: true, shopEnabled: true };
  // No photos and no products: neither page is listed.
  let xml = _test.buildSitemap({ site: base, slug: "x", hasProducts: false });
  assert.doesNotMatch(xml, /\/gallery/);
  assert.doesNotMatch(xml, /\/shop/);
  // Photos and products: both are listed.
  xml = _test.buildSitemap({ site: Object.assign({}, base, { galleryImages: ["https://a/b.jpg"] }), slug: "x", hasProducts: true });
  assert.match(xml, /\/gallery/);
  assert.match(xml, /\/shop/);
  // Blank photo entries do not count, and an unknown product count does not hide the shop.
  xml = _test.buildSitemap({ site: Object.assign({}, base, { galleryImages: ["  ", ""] }), slug: "x" });
  assert.doesNotMatch(xml, /\/gallery/);
  assert.match(xml, /\/shop/);
  // A team shop keeps its gallery (artist portfolios are not read here).
  xml = _test.buildSitemap({ site: Object.assign({}, base, { subscriptionPlan: "team_studio" }), slug: "x" });
  assert.match(xml, /\/gallery/);
  // Opening an empty page directly says noindex.
  const shell = "<html><head><title>x</title></head><body><div id=\"root\"></div></body></html>";
  const empty = _test.renderShopPage({ shell, slug: "x", site: base, services: [], parts: ["gallery"] });
  assert.match(empty, /noindex/);
  const full = _test.renderShopPage({ shell, slug: "x", site: Object.assign({}, base, { galleryImages: ["https://a/b.jpg"] }), services: [], parts: ["gallery"] });
  assert.doesNotMatch(full, /noindex/);
});
