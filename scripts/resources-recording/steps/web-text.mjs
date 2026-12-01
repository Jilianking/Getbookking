export default async (page, h) => {
  await h.wait(700);
  await h.click('[data-msg-open]:has-text("Tyler Nguyen")');
  await h.wait(1300);
  await h.click('#msgInput');
  await h.wait(300);
  await h.type("Congrats on your first one! I have Tuesday at 1:00 or Thursday at 4:00. Which works?", 38);
  await h.wait(500);
  await h.moveTo('#msgSend');
  await h.wait(1500);
};
