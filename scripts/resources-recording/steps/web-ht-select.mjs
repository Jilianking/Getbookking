export default async (page, h) => {
  await h.wait(600);
  await h.click('#msgMore');
  await h.wait(900);
  await h.click('[data-menu-act="select"]');
  await h.wait(1000);
  await h.click('.app-msg-wrap.is-out >> nth=0');
  await h.wait(900);
  await h.click('#msgSelForward');
  await h.wait(2200);
};
