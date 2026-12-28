// node web-run.mjs "<js expression run in page>"
// Playwright comes from the project's node_modules (or set PLAYWRIGHT_MODULE to its index.mjs).
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
const b = await chromium.connectOverCDP("http://localhost:9333");
const p = b.contexts()[0].pages()[0];
console.log(await p.evaluate(process.argv[2]));
process.exit(0);
