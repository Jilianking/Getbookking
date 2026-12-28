// Week view: drag Sage Brown from Friday to Tuesday, show the Move prompt. Never clicks Move.
export default async (page, h) => {
  await h.wait(800);
  const card = page.locator('text=Sage Brown').first();
  await h.moveTo(card);
  await h.wait(400);
  const b = await card.boundingBox();
  const sx = b.x + b.width / 2, sy = b.y + b.height / 2;
  const tx = sx - 2 * 163.5, ty = sy;
  await page.mouse.down();
  for (let i = 1; i <= 40; i++) {
    const p = i / 40, e = p < 0.5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2;
    await page.mouse.move(sx + (tx - sx) * e, sy + (ty - sy) * e);
    await page.waitForTimeout(22);
  }
  await h.wait(500);
  await page.mouse.up();
  await h.wait(1200);
  await h.moveTo('#calMoveGo');
  await h.wait(2200);
};
