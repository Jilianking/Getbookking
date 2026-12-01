export default async (page, h) => {
  await h.wait(600);
  await h.click('[data-filter="payments"]');
  await h.wait(1100);
  await h.click('[data-filter="payouts"]');
  await h.wait(1100);
  await h.click('[data-filter="all"]');
  await h.wait(800);
  await h.click('input[placeholder="Search activity"]');
  await h.type("Riley", 130);
  await h.wait(1600);
};
