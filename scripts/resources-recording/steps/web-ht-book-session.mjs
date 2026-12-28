export default async (page, h) => {
  await h.wait(600);
  await h.click('#msgPlus');
  await h.wait(900);
  await h.click('[data-msg-action="book"]');
  await h.wait(3000);
};
