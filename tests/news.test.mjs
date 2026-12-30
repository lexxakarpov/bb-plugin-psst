import assert from "node:assert/strict";
import { test } from "node:test";
import { News } from "../lib/news.ts";

const words = new TextDecoder();
/** An app that listens: each call gives the next thing it hears, or null once the line is dead. */
function listen(news) {
  const stop = new AbortController(), reader = news.listen(stop.signal).body.getReader();
  const hear = async () => { const { value, done } = await reader.read(); return done ? null : JSON.parse(words.decode(value).replace(/^data: /, "")); };
  return { hear, stop: () => stop.abort(), leave: () => reader.cancel() };
}

test("an app hears how things stand, every change and every command, and so does the next one", async () => {
  const news = new News(), first = news.revision;
  assert.equal(news.command({ action: "open" }), false, "nobody is there");
  const one = listen(news), other = listen(news);
  assert.deepEqual([await one.hear(), await other.hear()], [{ revision: first }, { revision: first }]);
  let followed = 0;
  news.follow(() => followed++);
  news.bump();
  assert.equal(news.command({ action: "say", text: "Hi", send: false }), true);
  for (const app of [one, other]) assert.deepEqual([await app.hear(), await app.hear()], [{ revision: first + 1 }, { command: { action: "say", text: "Hi", send: false } }]);
  assert.equal(followed, 1);
  one.stop();
  assert.equal(await one.hear(), null);
  assert.equal(news.command({ action: "open" }), true, "the other one is still there");
  await other.leave();
  await new Promise((done) => setTimeout(done));
  assert.equal(news.command({ action: "open" }), false, "an app that is gone does not count");
});

test("when the plugin stops, every line ends, and there are no news until it starts again", async () => {
  const news = new News(), app = listen(news), { revision } = news;
  await app.hear();
  news.close();
  assert.equal(await app.hear(), null);
  news.bump();
  assert.equal(news.revision, revision);
  assert.equal(await listen(news).hear(), null);
  news.open();
  assert.deepEqual(await listen(news).hear(), { revision });
  news.close();
});
