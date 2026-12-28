export default async (page, h) => {
  await h.wait(600);
  await h.click('#msgSearch');
  await h.wait(300);
  await h.type("Sof", 140);
  await h.wait(1200);
  await h.click('[data-msg-open]:has-text("Sofia Chen")');
  await h.wait(1800);
};
