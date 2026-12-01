// node web-rec.mjs <name> steps/<name>.mjs
// Connects to the open window, injects a visible cursor, records a CDP screencast while
// running the steps module (default export async (page, h) => {...}), saves frames + timings.
// Playwright comes from the project's node_modules (or set PLAYWRIGHT_MODULE to its index.mjs).
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
import fs from "fs";
const [name, stepsPath] = process.argv.slice(2);
const out = new URL(`./work/rawweb/${name}/`, import.meta.url).pathname;
fs.rmSync(out, { recursive: true, force: true });
fs.mkdirSync(out, { recursive: true });
const browser = await chromium.connectOverCDP("http://localhost:9333");
const ctx = browser.contexts()[0];
const page = ctx.pages().find((p) => p.url().includes("/app")) || ctx.pages()[0];

const CURSOR = `(() => {
  if (window.__gbCursor) return;
  const c = document.createElement('div');
  c.id = '__gbCursor';
  c.innerHTML = '<svg width="22" height="26" viewBox="0 0 22 26"><path d="M2 2v19.5l5.2-4.8 3.4 7.6 3.4-1.5-3.3-7.4H18z" fill="#111" stroke="#fff" stroke-width="1.6" stroke-linejoin="round"/></svg>';
  c.style.cssText = 'position:fixed;left:0;top:0;z-index:2147483647;pointer-events:none;transform:translate(-100px,-100px);filter:drop-shadow(0 2px 3px rgba(0,0,0,.25));transition:scale .1s;transform-origin:2px 2px';
  document.documentElement.appendChild(c);
  addEventListener('mousemove', e => { c.style.transform = 'translate(' + (e.clientX - 2) + 'px,' + (e.clientY - 2) + 'px)'; }, true);
  addEventListener('mousedown', () => { c.style.scale = '.85'; }, true);
  addEventListener('mouseup', () => { c.style.scale = '1'; }, true);
  window.__gbCursor = true;
})()`;
await page.evaluate(CURSOR);
page.on("framenavigated", () => page.evaluate(CURSOR).catch(() => {}));

let mouse = { x: 1100, y: 700 };
const h = {
  wait: (ms) => page.waitForTimeout(ms),
  async moveTo(sel, opts = {}) {
    const el = typeof sel === "string" ? page.locator(sel).first() : sel;
    const b = await el.boundingBox();
    if (!b) throw new Error("no box for " + sel);
    const x = b.x + b.width * (opts.fx ?? 0.5), y = b.y + b.height * (opts.fy ?? 0.5);
    const steps = 24;
    for (let i = 1; i <= steps; i++) {
      const p = i / steps, e = p < 0.5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2;
      await page.mouse.move(mouse.x + (x - mouse.x) * e, mouse.y + (y - mouse.y) * e);
      await page.waitForTimeout(16);
    }
    mouse = { x, y };
  },
  async click(sel, opts) { await h.moveTo(sel, opts); await page.waitForTimeout(150); await page.mouse.down(); await page.waitForTimeout(90); await page.mouse.up(); },
  async type(text, delay = 45) { await page.keyboard.type(text, { delay }); },
};
await page.mouse.move(mouse.x, mouse.y);

const cdp = await ctx.newCDPSession(page);
const times = [];
let n = 0;
cdp.on("Page.screencastFrame", async (f) => {
  const file = `f${String(n++).padStart(5, "0")}.jpg`;
  fs.writeFileSync(out + file, Buffer.from(f.data, "base64"));
  times.push([file, f.metadata.timestamp]);
  await cdp.send("Page.screencastFrameAck", { sessionId: f.sessionId }).catch(() => {});
});
await cdp.send("Page.startScreencast", { format: "jpeg", quality: 92, maxWidth: 2560, maxHeight: 1600, everyNthFrame: 1 });
await page.waitForTimeout(500);
const steps = (await import(new URL(stepsPath, `file://${process.cwd()}/`).href)).default;
try { await steps(page, h); } finally {
  await page.waitForTimeout(600);
  await cdp.send("Page.stopScreencast");
  fs.writeFileSync(out + "times.json", JSON.stringify(times));
  console.log("frames", times.length, "seconds", times.length ? (times.at(-1)[1] - times[0][1]).toFixed(1) : 0);
  process.exit(0);
}
