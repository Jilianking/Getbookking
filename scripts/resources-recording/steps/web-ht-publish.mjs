// Website editor with a waiting color change: point at "Publish to go live", click Publish, show Saved. (Restored to Classic/Original right after.)
export default async (page, h) => {
  await h.wait(800);
  await h.moveTo(page.locator('text=Publish to go live').first());
  await h.wait(1800);
  await h.click(page.locator('#saveBtn'));
  await h.wait(3500);
};
