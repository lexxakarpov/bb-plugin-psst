import assert from "node:assert/strict";
import { test } from "node:test";
import { linkMentions, mentionedThreads, plainMentions, tagsIn } from "../lib/mentions.ts";

const names = { thr_a1: "mint [live]", proj_b2: "moonlab" };
const nameOf = (_, id) => names[id] ?? null;

test("a thread named in a message becomes a link, a project its name", () => {
  assert.equal(linkMentions("Passed on to @thread:thr_a1, project @project:proj_b2.", nameOf), "Passed on to [mint \\[live\\]](psst-thread:thr_a1), project **moonlab**.");
  assert.equal(linkMentions("| a |\n|---|\n| @thread:thr_a1#msg=42 |", nameOf), "| a |\n|---|\n| [mint \\[live\\]](psst-thread:thr_a1) |");
  assert.equal(linkMentions("> **yes** @thread:thr_a1\n\n- @thread:thr_a1", nameOf), "> **yes** [mint \\[live\\]](psst-thread:thr_a1)\n\n- [mint \\[live\\]](psst-thread:thr_a1)");
});

test("code, links, addresses and unknown threads stay as they are", () => {
  for (const text of ["`@thread:thr_a1`", "```\n@thread:thr_a1\n```", "[x @thread:thr_a1](https://e.com)", "me@thread:thr_a1", "@thread:thr_zz", "no links"]) {
    assert.equal(linkMentions(text, nameOf), text);
  }
});

test("notices are plain text", () => {
  assert.equal(plainMentions("Done, see @thread:thr_a1 and @thread:thr_zz", nameOf), "Done, see mint [live] and @thread:thr_zz");
  assert.deepEqual(mentionedThreads("@thread:thr_a1 @project:proj_b2 @thread:thr_zz#msg=3"), ["thr_a1", "thr_zz"]);
});

test("a tag is sent with its place in the text and what it stands for", () => {
  const resourceOf = (kind, id) => (names[id] ? { kind, id, label: names[id] } : null);
  const text = "😀 do it as in @thread:thr_a1, @project:proj_b2 and @thread:thr_zz";
  const tags = tagsIn(text, resourceOf);
  assert.deepEqual(tags.map(({ start, end }) => text.slice(start, end)), ["@thread:thr_a1", "@project:proj_b2"]);
  assert.deepEqual(tags.map(({ resource }) => resource.label), ["mint [live]", "moonlab"]);
  assert.deepEqual(tagsIn("me@thread:thr_a1, @thread:thr_a1#msg=42", resourceOf), [], "an address, and a single message");
});
