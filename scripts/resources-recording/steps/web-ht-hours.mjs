// Settings > Scheduling & hours > Monday opens 11:00 AM. Never clicks Save.
export default async (page, h) => {
  const f = () => page.frameLocator('iframe[src*="settings?embed"]');
  await h.wait(700);
  await h.click(f().locator('text=Scheduling & hours').first());
  await h.wait(1800);
  await h.click(f().locator('input[data-open="mon"]'), { fx: 0.12 });
  await h.wait(400);
  await page.keyboard.type('11', { delay: 220 });
  await h.wait(500);
  await page.keyboard.press('Tab');
  await h.wait(2000);
};
