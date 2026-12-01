export default async (page, h) => {
  await h.wait(800);
  await h.moveTo('#payTotal');
  await h.wait(900);
  await h.click('.app-pay-filters [data-filter="payments"]');
  await h.wait(900);
  for (let i = 0; i < 14; i++) { await page.mouse.wheel(0, 40); await h.wait(28); }
  await h.wait(900);
  for (let i = 0; i < 14; i++) { await page.mouse.wheel(0, -40); await h.wait(28); }
  await h.wait(500);
  await h.click('.app-pay-filters [data-filter="all"]');
  await h.wait(1200);
};
