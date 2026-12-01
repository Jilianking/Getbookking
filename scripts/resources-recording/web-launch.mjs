// Opens a Chromium window (kept signed in via web-profile) with a debugging port so
// other scripts can drive and record it. Leave running in the background.
// Playwright comes from the project's node_modules (or set PLAYWRIGHT_MODULE to its index.mjs).
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
const dir = new URL("./work/web-profile/", import.meta.url).pathname;
const ctx = await chromium.launchPersistentContext(dir, {
  headless: false,
  viewport: { width: 1280, height: 800 },
  deviceScaleFactor: 2,
  args: ["--remote-debugging-port=9333", "--window-size=1300,900"],
});
const page = ctx.pages()[0] || (await ctx.newPage());
await page.goto(process.argv[2] || "http://localhost:4001/app");
console.log("ready");
await new Promise(() => {});
