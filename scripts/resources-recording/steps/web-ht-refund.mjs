import { demoPaymentRoutes } from "./_demo-routes.mjs";
export default async (page, h) => {
  await demoPaymentRoutes(page);
  await h.wait(600);
  await h.click('.app-pay-tx.is-link >> nth=0');
  await h.wait(1800);
  await h.click('#payDetailRefundBtn');
  await h.wait(900);
  await h.click('#payRefundAmt');
  await page.keyboard.press("Meta+A");
  await h.type("100", 160);
  await h.wait(700);
  await h.moveTo('#payRefundSubmit');
  await h.wait(1500);
};
