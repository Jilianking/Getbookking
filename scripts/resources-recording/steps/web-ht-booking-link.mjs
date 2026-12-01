export default async (page, h) => {
  await h.wait(600);
  await h.click('#msgPlus');
  await h.wait(900);
  await h.click('[data-msg-action="link"]');
  await h.wait(1400);
  await h.moveTo('#msgSend');
  await h.wait(1500);
};
