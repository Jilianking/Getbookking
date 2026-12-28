// node web-shot.mjs [url] -> screenshots the recording window to work/shot.png (optionally navigating first)
// Playwright comes from the project's node_modules (or set PLAYWRIGHT_MODULE to its index.mjs).
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
const b = await chromium.connectOverCDP("http://localhost:9333");
const p = b.contexts()[0].pages()[0];
if (process.argv[2]) { await p.goto(process.argv[2]); await p.waitForTimeout(3500); }
await p.screenshot({ path: new URL("./work/shot.png", import.meta.url).pathname, scale: "css" });
console.log(p.url());
process.exit(0);
