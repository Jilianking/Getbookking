// Plan & billing > Website domain: search "northlinetattoo", show prices. Never clicks Buy.
export default async (page, h) => {
  const f = () => page.frameLocator('iframe[src*="billing?embed"]');
  await h.wait(600);
  await f().locator('#domainSection').evaluate((e) => e.scrollIntoView({ behavior: 'smooth', block: 'center' }));
  await h.wait(1500);
  await h.click(f().locator('#domainQuery'), { fx: 0.3 });
  await h.wait(400);
  await h.type('northlinetattoo', 90);
  await h.wait(600);
  await h.click(f().locator('#domainSearchBtn'));
  await f().locator('#domainResults button:has-text("Buy")').first().waitFor({ timeout: 90000 }).catch(() => {});
  await h.wait(2500);
  await f().locator('#domainResults').evaluate((e) => e.scrollIntoView({ behavior: 'smooth', block: 'center' }));
  await h.wait(1800);
  await h.moveTo(f().locator('#domainResults li').first(), { fx: 0.4 });
  await h.wait(2500);
};
