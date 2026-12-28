export default async (page, h) => {
  await h.wait(600);
  await h.click('#msgPlus');
  await h.wait(900);
  await h.click('[data-msg-action="quick"]');
  await h.wait(1000);
  await h.click('[data-quick="1"]');
  await h.wait(1200);
  await h.moveTo('#msgSend');
  await h.wait(1400);
};
