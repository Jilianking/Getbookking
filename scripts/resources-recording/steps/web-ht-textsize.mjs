// Website editor: click the tiny tagline, A+ three times (10 -> 17). Waits for Publish; undone after recording, never published.
export default async (page, h) => {
  const f = page.frameLocator('#previewFrame');
  await h.wait(900);
  await h.click(f.locator('text=/permanent, on purpose/i').first());
  await h.wait(1500);
  const plus = page.locator('button:has-text("A+")').first();
  await h.moveTo(plus);
  await h.wait(500);
  for (let i = 0; i < 7; i++) { await h.click(plus); await h.wait(550); }
  await h.wait(800);
  await h.moveTo(page.locator('text=Publish to go live').first().or(page.locator('#saveBtn')));
  await h.wait(2200);
};
