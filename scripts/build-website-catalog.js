#!/usr/bin/env node
/**
 * Builds functions/websiteCatalog.json: the website editor's options, for the AI assistant's website tools.
 *
 *   node scripts/build-website-catalog.js           build once
 *   node scripts/build-website-catalog.js --check   exit 1 if the catalog is out of date (no writes)
 *
 * The server can't load the web files, so this copies what it needs from them:
 *   - templates, the fields a saved version keeps, text fields, and template colors
 *     (web/marketing/assets/design-app.js)
 *   - color palettes (web/marketing/assets/design-palettes.js, itself made from the iPhone app)
 *   - every text spot on the shop websites and its built-in wording (web/src/site/)
 *
 * Run it after changing any of those, the same as scripts/build-site.js.
 */
"use strict";

const fs = require("fs");
const path = require("path");
const vm = require("vm");

const ROOT = path.join(__dirname, "..");
const DESIGN_APP = path.join(ROOT, "web", "marketing", "assets", "design-app.js");
const PALETTES = path.join(ROOT, "web", "marketing", "assets", "design-palettes.js");
const SITE_SRC = path.join(ROOT, "web", "src", "site");
const OUT_FILE = path.join(ROOT, "functions", "websiteCatalog.json");

/** The literal after `var NAME =` in design-app.js, read up to its matching bracket. */
function literal(source, name) {
  const start = source.indexOf("var " + name + " =");
  if (start === -1) throw new Error("design-app.js has no " + name);
  const open = source.slice(start).search(/[[{]/) + start;
  let depth = 0;
  let quote = "";
  for (let i = open; i < source.length; i++) {
    const ch = source[i];
    if (quote) {
      if (ch === "\\") i++;
      else if (ch === quote) quote = "";
      continue;
    }
    if (ch === "'" || ch === '"') quote = ch;
    else if (ch === "/" && source[i + 1] === "/") i = source.indexOf("\n", i);
    else if (ch === "[" || ch === "{") depth++;
    else if (ch === "]" || ch === "}") {
      depth--;
      if (depth === 0) return vm.runInNewContext("(" + source.slice(open, i + 1) + ")");
    }
  }
  throw new Error("Could not read " + name);
}

/**
 * Text spots: wcSpan(tenant, 'wc.luxe.heroCta', 'Default') and the other helpers that read webCopyOverrides.
 * heroTitleSpan's default is the website name, so headlines have no wording of their own here.
 */
function textSpots() {
  const files = [];
  for (const dir of [SITE_SRC, path.join(SITE_SRC, "templates")]) {
    for (const f of fs.readdirSync(dir).sort()) if (f.endsWith(".js")) files.push(path.join(dir, f));
  }
  const re = /\b(?:wcSpan|wcSpanMultiline|webCopyOverrideText|wcLabelBlock|webCopyHasExplicit|heroTitleSpan)\(\s*tenant\s*,\s*'(wc\.[A-Za-z0-9_.]+)'\s*(?:,\s*('(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*"))?/g;
  const spots = {};
  for (const file of files) {
    const source = fs.readFileSync(file, "utf8");
    let m;
    while ((m = re.exec(source))) {
      const key = m[1];
      // Keys built from pieces ('wc.charter.sidebar.' + id) aren't single spots.
      if (key.endsWith(".")) continue;
      const wording = m[2] ? vm.runInNewContext(m[2]) : null;
      if (!spots[key]) spots[key] = { default: null };
      if (spots[key].default == null && wording != null) spots[key].default = wording;
    }
  }
  return Object.keys(spots).sort().reduce((out, k) => ((out[k] = spots[k]), out), {});
}

/** Each template's home page sections: renderPageSections(tenant, 'home', [{ id, label, html }, ...]). */
function homeSections() {
  const out = {};
  for (const family of ["classic", "luxe", "blade", "stonecut", "studio12"]) {
    const source = fs.readFileSync(path.join(SITE_SRC, "templates", family + ".js"), "utf8");
    const start = source.search(/renderPageSections\(tenant, 'home', \[/);
    if (start === -1) throw new Error(family + ".js has no home section list");
    const end = source.indexOf("])", start);
    const block = source.slice(start, end);
    const list = [];
    const re = /\{\s*id:\s*'([a-z0-9-]+)',\s*label:\s*'([^']*)'/g;
    let m;
    while ((m = re.exec(block))) list.push({ id: m[1], label: m[2] });
    out[family] = list;
  }
  return out;
}

/** Every button that can take a look (solid, outline, pill, link): the data-cta-key values in the site code. */
function buttonKeys() {
  const keys = new Set();
  for (const dir of [SITE_SRC, path.join(SITE_SRC, "templates")]) {
    for (const f of fs.readdirSync(dir).sort()) {
      if (!f.endsWith(".js")) continue;
      const source = fs.readFileSync(path.join(dir, f), "utf8");
      const re = /data-cta-key="(wc\.[A-Za-z0-9_.]+)"/g;
      let m;
      while ((m = re.exec(source))) keys.add(m[1]);
    }
  }
  return Array.from(keys).sort();
}

/** Layout choices per section, keyed by template family where a template changes them. */
function layouts(templates) {
  const app = fs.readFileSync(DESIGN_APP, "utf8");
  const options = literal(app, "LAYOUT_OPTIONS");
  const familyOfTheme = {};
  templates.forEach((t) => { if (t.id) familyOfTheme[t.id] = t.family; });
  const byFamily = (map) => Object.keys(map).reduce((o, theme) => ((o[familyOfTheme[theme] || theme] = map[theme]), o), {});
  return {
    options: Object.keys(options).reduce((o, slot) => ((o[slot] = options[slot].map((x) => ({ id: x.id, label: x.label }))), o), {}),
    hidden: byFamily(literal(app, "LAYOUT_OPTION_HIDDEN")),
    unsupported: byFamily(literal(app, "LAYOUT_UNSUPPORTED")),
    alignSlots: literal(app, "ALIGN_SLOTS"),
  };
}

function build() {
  const app = fs.readFileSync(DESIGN_APP, "utf8");
  const sandbox = { window: {} };
  vm.runInNewContext(fs.readFileSync(PALETTES, "utf8"), sandbox);
  const templates = literal(app, "TEMPLATES").map((t) => ({
    family: t.family,
    id: t.id || null,
    name: t.name,
    about: t.subtitle,
    charterOnly: !!t.charterOnly,
  }));
  const catalog = {
    note: "Generated by scripts/build-website-catalog.js. Do not edit by hand.",
    templates,
    historyKeys: literal(app, "HISTORY_KEYS"),
    siteTextFields: Object.keys(literal(app, "SITE_TEXT_FIELDS")),
    fieldLabels: literal(app, "FIELD_LABELS"),
    businessInfoSpots: literal(app, "BUSINESS_INFO_SPOTS"),
    templateColors: literal(app, "DEFAULT_PALETTES"),
    palettes: sandbox.window.BK_PALETTES,
    textSpots: textSpots(),
    layouts: layouts(templates),
    homeSections: homeSections(),
    buttons: buttonKeys(),
  };
  return JSON.stringify(catalog, null, 1) + "\n";
}

const out = build();
if (process.argv.includes("--check")) {
  const current = fs.existsSync(OUT_FILE) ? fs.readFileSync(OUT_FILE, "utf8") : "";
  if (current !== out) {
    console.error("functions/websiteCatalog.json is out of date. Run: node scripts/build-website-catalog.js");
    process.exit(1);
  }
  console.log("functions/websiteCatalog.json is up to date.");
} else {
  fs.writeFileSync(OUT_FILE, out);
  const c = JSON.parse(out);
  console.log(
    "Wrote functions/websiteCatalog.json: " + c.templates.length + " templates, " +
    Object.keys(c.palettes.families).length + " palette families, " + Object.keys(c.textSpots).length + " text spots, " +
    (out.length / 1024).toFixed(0) + " KB"
  );
}
