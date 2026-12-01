export default async (page, h) => {
  await h.wait(600);
  await h.click('#payTakeBtn');
  await h.wait(900);
  await h.click('#payTakeAmt');
  await h.type("100", 140);
  await h.wait(400);
  await h.click('#payTakeFor');
  await h.type("Fine-line tattoo", 45);
  await h.wait(300);
  await h.click('#payTakeName');
  await h.type("Tyler Nguyen", 45);
  await h.wait(600);
  await h.click('#payTakeTabLink');
  await h.wait(800);
  await h.moveTo('#payTakeText');
  await h.wait(1800);
};
