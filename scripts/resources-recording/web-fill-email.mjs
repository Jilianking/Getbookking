// Playwright comes from the project's node_modules (or set PLAYWRIGHT_MODULE to its index.mjs).
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
const b = await chromium.connectOverCDP("http://localhost:9333");
const p = b.contexts()[0].pages()[0];
const email = p.locator('input[type="email"], input[name="email"], #email').first();
await email.fill(process.argv[2]);
console.log("filled on", p.url());
process.exit(0);
