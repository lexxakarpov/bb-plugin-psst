import assert from "node:assert/strict";
import { test } from "node:test";
import { findThreads, readWords } from "../lib/reading.ts";

const nothing = { action: "none", threadWords: null, toWords: null, mentions: [] };
const reader = (route) => ({ route: async () => ({ value: route && { ...nothing, ...route }, by: "Fast", reason: null }) });

test("a thread with a tag stays that thread when the model names only its id", async () => {
  const text = "can you pick up @project:proj_b2 in the thread @thread:thr_a1";
  // What a model has really answered to words like these.
  const answer = { mentions: [{ name: "thr_a1", words: "@thread:thr_a1", to: true }], toWords: "in the thread @thread:thr_a1" };
  const { value, by } = await readWords(reader(answer), text);
  assert.deepEqual(value.mentions, [{ name: "@thread:thr_a1", words: "@thread:thr_a1", to: true }]);
  assert.deepEqual([value.toWords, by], ["in the thread @thread:thr_a1", "Fast"]);
});

test("whatever part of the tag comes back, and however the thread is asked for", async () => {
  const text = "look at thread @thread:thr_a1#msg=42, @thread:thr_a12 and mint";
  const named = async (name, words = name) => (await readWords(reader({ mentions: [{ name, words, to: false }] }), text)).value.mentions[0];
  for (const name of ["thr_a1", "thread:thr_a1", "@thread:thr_a1", "@thread:thr_a1#msg=42"]) assert.equal((await named(name)).name, "@thread:thr_a1#msg=42");
  assert.deepEqual(await named("thr_a12", "thr_a12"), { name: "@thread:thr_a12", words: "@thread:thr_a12", to: false });
  assert.deepEqual(await named("mint", "and mint"), { name: "mint", words: "and mint", to: false }, "a name that was only said");
  assert.equal((await readWords(reader({ action: "open", threadWords: "thr_a1" }), "open @thread:thr_a1")).value.threadWords, "@thread:thr_a1");
});

test("without a tag, or without an answer, nothing changes", async () => {
  const mentions = [{ name: "thr_a1", words: "thr_a1", to: false }];
  assert.deepEqual((await readWords(reader({ mentions }), "what is thr_a1")).value.mentions, mentions);
  assert.equal((await readWords(reader(null), "see @thread:thr_a1")).value, null);
});

test("nobody looks for a thread with a tag", async () => {
  const asked = [];
  const router = { find: async (...question) => (asked.push(question), { value: ["thr_zz"], by: "Fast", reason: null }) };
  assert.deepEqual(await findThreads(router, "open @thread:thr_a1", { threadWords: "@thread:thr_a1", projectId: null }), { value: ["thr_a1"], by: null, reason: null });
  assert.equal(asked.length, 0);
  assert.deepEqual((await findThreads(router, "open mint", { threadWords: "mint", projectId: null }, ["thr_b"])).value, ["thr_zz"]);
  await findThreads(router, "open the one in moonlab", { threadWords: null, projectId: "proj_b2" });
  assert.deepEqual(asked, [["open mint", { threadWords: "mint", projectId: null }, ["thr_b"]], ["open the one in moonlab", { threadWords: null, projectId: "proj_b2" }, []]]);
});
