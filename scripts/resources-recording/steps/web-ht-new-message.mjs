export default async (page, h) => {
  await h.wait(600);
  await h.click('#msgNewBtn');
  await h.wait(900);
  await h.click('#msgTo');
  await h.type("Bla", 140);
  await h.wait(900);
  await h.click('#msgToSuggest :is(button,li,[role=option]) >> nth=0');
  await h.wait(900);
  await h.click('#msgInput');
  await h.type("Hi Blake! Your sketch is ready to review.", 40);
  await h.wait(500);
  await h.moveTo('#msgSend');
  await h.wait(1500);
};
