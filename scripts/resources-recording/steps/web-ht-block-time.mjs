// Calendar > + New > Block time > Friday Dec 4, All day, "Day off". Never clicks Save.
export default async (page, h) => {
  await h.wait(700);
  await h.click('#calNew');
  await h.wait(600);
  await h.click('[data-new-kind="block"]');
  await h.wait(1200);
  await h.click('#calBlockDate', { fx: 0.12 });
  await h.wait(300);
  await page.locator('#calBlockDate').fill('2026-12-04');
  await h.wait(700);
  await h.click('#calBlockAllDay');
  await h.wait(900);
  await h.click('#calBlockLabel');
  await h.type('Day off', 110);
  await h.wait(500);
  await h.moveTo('#calBlockSave');
  await h.wait(1800);
};
