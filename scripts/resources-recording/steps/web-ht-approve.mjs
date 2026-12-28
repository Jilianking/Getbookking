// Requests > open Sofia Chen's consultation > Schedule it > point at Confirm. Never clicks Confirm or Decline.
export default async (page, h) => {
  await h.wait(700);
  await h.click('text=Sofia Chen');
  await h.wait(1800);
  const d = page.locator('#reqDate');
  await d.scrollIntoViewIfNeeded();
  await h.wait(400);
  await h.moveTo('#reqDate');
  await h.wait(700);
  await h.moveTo('#reqTime');
  await h.wait(700);
  await h.moveTo('[data-req-act="confirm"]');
  await h.wait(1800);
};
