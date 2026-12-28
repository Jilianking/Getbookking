export default async (page, h) => {
  await h.wait(600);
  await h.click('#payTakeBtn');
  await h.wait(1000);
  await h.click('#payTakeAmt');
  await h.type("100", 150);
  await h.wait(400);
  await h.click('#payTakeName');
  await h.type("Bla", 150);
  await h.wait(1500);
  await h.click('.app-take-client-menu button:has-text("Blake Brooks")');
  await h.wait(1600);
};
