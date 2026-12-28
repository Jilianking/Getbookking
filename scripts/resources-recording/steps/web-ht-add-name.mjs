import { demoPaymentRoutes } from "./_demo-routes.mjs";
export default async (page, h) => {
  await demoPaymentRoutes(page);
  await h.wait(600);
  await h.click('.app-pay-tx.is-link >> nth=0');
  await h.wait(1800);
  await h.click('#payDetailNameBtn');
  await h.wait(1600);
  await h.click('#payNameSheet :text("Avery Torres") >> nth=0');
  await h.wait(1800);
};
