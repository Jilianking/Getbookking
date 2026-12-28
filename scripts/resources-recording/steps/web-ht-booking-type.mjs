// Settings > Business settings > Booking settings > Approve and deposit + $100. Never clicks Save.
export default async (page, h) => {
  const f = () => page.frameLocator('iframe[src*="settings?embed"]');
  await h.wait(700);
  await h.click(f().locator('text=Business settings').first());
  await h.wait(1300);
  await h.click(f().locator('text=Booking settings').first());
  await h.wait(1600);
  const sel = f().locator('#bkType');
  await h.click(sel);
  await h.wait(500);
  await sel.selectOption('approve_and_deposit');
  await page.keyboard.press('Escape').catch(() => {});
  await h.wait(1300);
  await h.click(f().locator('input[aria-label="Deposit amount"]'));
  await h.wait(300);
  await h.type('100', 160);
  await h.wait(2000);
};
