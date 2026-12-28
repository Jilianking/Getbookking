// Insights > Build report: show dates, what to include, PDF or CSV. Never clicks Export (that saves a file).
export default async (page, h) => {
  await h.wait(900);
  await h.click('[data-ins-report]');
  await h.wait(1800);
  const sec = page.locator('input[name="rsec"]').last();
  await sec.evaluate((e) => e.scrollIntoView({ behavior: 'smooth', block: 'center' })).catch(() => {});
  await h.wait(1600);
  await h.click('input[name="rformat"][value="csv"]');
  await h.wait(1200);
  await h.click('input[name="rformat"][value="pdf"]');
  await h.wait(900);
  await h.moveTo('[data-rep-export]');
  await h.wait(2200);
};
