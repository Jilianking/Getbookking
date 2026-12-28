export default async (page, h) => {
  await h.wait(600);
  await h.click('#payTakeBtn');
  await h.wait(1000);
  await h.click('#payTakeAmt');
  await h.type("100", 150);
  await h.wait(500);
  await h.click('#payTakeTabLink');
  await h.wait(1200);
  await h.moveTo('button:has-text("Text pay link")');
  await h.wait(1500);
};
