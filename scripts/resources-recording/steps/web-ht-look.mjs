// Website editor: Templates -> Blade (saves live; restored to Classic afterwards), then Palettes -> Dark -> Rust Night (waits for Publish; never published).
export default async (page, h) => {
  await h.wait(900);
  await h.click(page.locator('button:has-text("TEMPLATES")').first());
  await h.wait(1600);
  await h.moveTo(page.locator('text=Blade').first());
  await h.wait(500);
  await h.click(page.locator('text=Blade').first());
  await h.wait(9000);
  const back = page.locator('text=BACK TO CANVAS');
  if (await back.isVisible().catch(() => false)) { await h.click(back); await h.wait(2500); }
  await h.click(page.locator('button:has-text("PALETTES")').first());
  await h.wait(1300);
  await h.click(page.locator('button:has-text("DARK")').first());
  await h.wait(1200);
  await h.click(page.locator('text=Rust Night').first());
  await h.wait(1500);
  await page.keyboard.press('Escape');
  await h.moveTo(page.locator('#saveBtn'));
  await h.wait(2500);
};
