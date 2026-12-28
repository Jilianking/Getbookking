// Insights: 90 days, 12 months, compare with last year, filter to one team member.
// Selects are changed with selectOption (native dropdown popups don't show in the screencast).
export default async (page, h) => {
  await h.wait(900);
  await h.click('[data-ins-range="90"]');
  await h.wait(2300);
  await h.click('[data-ins-range="365"]');
  await h.wait(2300);
  await h.moveTo('select[data-ins="compare"]');
  await h.wait(500);
  await page.locator('select[data-ins="compare"]').selectOption('year');
  await h.wait(2400);
  const staff = page.locator('select[data-ins="staff"]');
  if (await staff.count()) {
    await h.moveTo('select[data-ins="staff"]');
    await h.wait(500);
    const label = await staff.locator('option').nth(2).textContent().catch(() => null);
    if (label) await staff.selectOption({ label: label.trim() });
    await h.wait(3200);
  }
};
