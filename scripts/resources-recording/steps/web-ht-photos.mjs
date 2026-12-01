export default async (page, h) => {
  const files = ["/Users/jilianking/Projects/Test/scripts/resources-recording/work/sample-photos/sketch-mandala.jpg", "/Users/jilianking/Projects/Test/scripts/resources-recording/work/sample-photos/flash-geometric.jpg", "/Users/jilianking/Projects/Test/scripts/resources-recording/work/sample-photos/sketch-botanical.jpg"];
  page.once("filechooser", (fc) => fc.setFiles(files).catch(() => {}));
  await h.wait(600);
  await h.click('#msgPlus');
  await h.wait(900);
  await h.click('[data-msg-action="photo"]');
  await h.wait(2200);
  await h.moveTo('#msgSend');
  await h.wait(1600);
};
