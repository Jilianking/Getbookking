// Website editor: click the Featured section, Add section -> FAQ. Waits for Publish; removed after recording, never published.
export default async (page, h) => {
  await h.wait(900);
  await h.moveTo(page.locator('#previewFrame'), { fx: 0.7, fy: 0.58 });
  await h.wait(300);
  await page.mouse.down(); await page.waitForTimeout(80); await page.mouse.up();
  await h.wait(1500);
  const add = page.locator('[data-add-section-toggle]').first();
  await add.evaluate((e) => e.scrollIntoView({ behavior: 'smooth', block: 'center' }));
  await h.wait(900);
  await h.click(add);
  await h.wait(1300);
  await h.moveTo(page.locator('[data-add-block="faq"]').first());
  await h.wait(700);
  await h.click(page.locator('[data-add-block="faq"]').first());
  await h.wait(3500);
  await h.moveTo(page.locator('#saveBtn'));
  await h.wait(2000);
};
