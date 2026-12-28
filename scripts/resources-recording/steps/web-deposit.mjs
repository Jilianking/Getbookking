export default async (page, h) => {
  await h.wait(600);
  await h.click('#msgPlus');
  await h.wait(900);
  await h.click('[data-msg-action="deposit"]');
  await h.wait(900);
  await h.click('[data-pay-amt="100"]');
  await h.wait(700);
  await h.moveTo('#msgPaySend');
  await h.wait(1800);
};
