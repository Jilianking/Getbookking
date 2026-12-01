export default async (page, h) => {
  await h.wait(600);
  await h.click('#payTakeBtn');
  await h.wait(1000);
  await h.click('#payTakeAmt');
  await h.type("100", 150);
  await h.wait(500);
  await h.moveTo('#payTakeTip');
  await h.wait(300);
  await page.selectOption('#payTakeTip', '20');
  await h.wait(1600);
  await h.moveTo('#payTakeContinue');
  await h.wait(1400);
};
