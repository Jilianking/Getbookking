// Website editor > Booking: Form style Guided, Form fields > Approx size: Required. Waits for Publish; undone after recording, never published.
export default async (page, h) => {
  await h.wait(900);
  const sel = page.locator('select').filter({ has: page.locator('option[value="guided"]') }).first();
  await h.click(sel);
  await h.wait(400);
  await sel.selectOption('guided');
  await h.wait(2200);
  await h.click(page.locator('#bookFieldsTitle'));
  await h.wait(1200);
  const box = page.locator('input[data-field="required"][data-index="4"]');
  const label = page.locator('input[data-field="label"][data-index="4"]');
  await label.evaluate((e) => e.scrollIntoView({ behavior: 'smooth', block: 'center' }));
  await h.wait(1200);
  await h.moveTo(label);
  await h.wait(900);
  await h.click(box);
  await h.wait(1500);
  await h.moveTo(page.locator('#saveBtn'));
  await h.wait(2200);
};
