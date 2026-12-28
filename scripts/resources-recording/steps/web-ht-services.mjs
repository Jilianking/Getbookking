// Website editor > Booking panel: Small piece price 250 -> 275 (saves right away; set back to 250 after recording).
export default async (page, h) => {
  await h.wait(900);
  await h.click(page.locator('text=Small piece').first());
  await h.wait(1200);
  const price = page.locator('input[data-svc="price"]').first();
  await h.click(price, { fx: 0.3 });
  await page.keyboard.press('Meta+A');
  await h.wait(300);
  await h.type('275', 160);
  await h.wait(1800);
  await h.moveTo(page.locator('text=/From \\$275/').first());
  await h.wait(2200);
};
