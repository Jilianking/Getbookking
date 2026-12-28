export default async (page, h) => {
  await h.wait(600);
  await h.click('#payWithdrawBtn');
  await h.wait(1300);
  await h.click('#payWithdrawSheet label:has-text("Instant")');
  await h.wait(900);
  await h.moveTo('#payWithdrawSheet button:has-text("Withdraw")');
  await h.wait(1600);
};
