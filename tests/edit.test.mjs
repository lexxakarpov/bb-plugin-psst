import assert from "node:assert/strict";
import { test } from "node:test";
import { toChatItems } from "../lib/chat.ts";
import { editMessage } from "../lib/edit.ts";

const row = (rest) => ({ id: "m", kind: "conversation", role: "user", initiator: "user", text: "hello", turnId: "t", sourceSeqStart: 7, sourceSeqEnd: 7, startedAt: 0, completedAt: 0, turnRequest: { kind: "message", status: "accepted", isGrouped: false }, ...rest });
const seqOf = (rest) => toChatItems([row(rest)])[0]?.edit;

test("the messages bb itself lets the user edit can be edited, and no others", () => {
  assert.equal(seqOf({}), 7);
  const turnRequest = { kind: "message", status: "accepted", isGrouped: false };
  for (const rest of [
    { turnRequest: { ...turnRequest, status: "pending" } },
    { turnRequest: { ...turnRequest, isGrouped: true } },
    { turnRequest: { ...turnRequest, kind: "steer" } },
    { initiator: "agent", senderThreadId: "thr_b", threadId: "thr_a" },
    { role: "assistant" },
    { attachments: { imageUrls: ["https://e.com/a.png"], localFileDetails: [] } },
    { text: "a".repeat(64_001) },
  ]) assert.equal(seqOf(rest), undefined, JSON.stringify(rest).slice(0, 80));
  const [late] = toChatItems([row({ turnRequest: { ...turnRequest, kind: "steer" } })]);
  assert.deepEqual([late.midway, late.text], [true, "hello"], "the window tells why");
});

test("a long message comes back whole for editing, though not all of it is drawn", () => {
  const [item] = toChatItems([row({ text: "a".repeat(30_000) })]);
  assert.deepEqual([item.text.length, item.parts[0].text.length], [30_000, 24_000]);
});

const thread = (input, seq = 7) => {
  const asked = [];
  const list = async () => {
    if (!input) throw new Error("bb is busy");
    return [{ seq, type: "client/turn/requested", data: { input } }];
  };
  return { asked, sdk: { threads: { events: { list }, editMessage: async (request) => void asked.push(request) } } };
};
const edit = (text, attachments = []) => ({ threadId: "thr", seq: 7, text, attachments });
const mark = (text, word, resource) => ({ start: text.indexOf(word), end: text.indexOf(word) + word.length, resource });

test("bb gets the new words, the place they belong to, and what is still marked in them", async () => {
  const before = "/plan check @src/a.ts or @src/b.ts";
  const marks = [mark(before, "/plan", { kind: "command" }), mark(before, "@src/a.ts", { kind: "path", path: "a" }), mark(before, "@src/b.ts", { kind: "path", path: "b" })];
  const bb = thread([{ type: "text", text: before, mentions: marks }]);
  const after = "First @src/b.ts, then @thread:thr_a1. /planning and /plan";
  await editMessage(bb, edit(after), [mark(after, "@thread:thr_a1", { kind: "thread" })]);
  const [{ operationId, input, ...rest }] = bb.asked;
  assert.deepEqual(rest, { threadId: "thr", expectedRequestSequence: 7 });
  assert.match(operationId, /^[\w-]{36}$/);
  assert.deepEqual(input[0].mentions.map(({ start, end, resource }) => [after.slice(start, end), resource.kind]), [["@src/b.ts", "path"], ["@thread:thr_a1", "thread"], ["/plan", "command"]]);
  assert.equal(input[0].mentions[2].start, after.length - 5, "not the start of another word");
});

test("what was marked twice stays marked twice, and nothing is marked over a tag", async () => {
  const before = "@thread:thr_a1 @a.ts @a.ts";
  const file = { kind: "path" };
  const bb = thread([{ type: "text", text: before, mentions: [mark(before, "@thread:thr_a1", { kind: "thread" }), mark(before, "@a.ts", file), { start: 21, end: 26, resource: file }] }]);
  await editMessage(bb, edit(before), [mark(before, "@thread:thr_a1", { kind: "thread", label: "new name" })]);
  assert.deepEqual(bb.asked[0].input[0].mentions.map(({ start, resource }) => [start, resource.label ?? ""]), [[0, "new name"], [15, ""], [21, ""]]);
});

test("files of the message are sent as they were, new ones after them, words are not needed", async () => {
  const picture = { type: "localImage", path: "a-1.png", name: "a.png", mimeType: "image/png", sizeBytes: 5 };
  const plan = { type: "localFile", path: "plan-1.pdf" };
  const bb = thread([{ type: "text", text: "have a look", mentions: [] }, picture]);
  await editMessage(bb, edit("", [{ type: "localImage", path: "a-1.png" }, plan]), []);
  assert.deepEqual(bb.asked[0].input, [picture, plan]);
});

test("without the message as it was sent, the new words go alone", async () => {
  const other = [{ type: "text", text: "@a.ts", mentions: [{ start: 0, end: 5, resource: { kind: "path" } }] }];
  for (const bb of [thread(null), thread(other, 9)]) {
    await editMessage(bb, edit("@a.ts"), []);
    assert.deepEqual(bb.asked[0].input, [{ type: "text", text: "@a.ts", mentions: [] }]);
  }
});

test("a message sent anew may allow the agent more or less than before", async () => {
  const { asked, sdk } = thread([]);
  await editMessage({ sdk }, { ...edit("hello"), permissionMode: "auto" }, []);
  await editMessage({ sdk }, edit("hello"), []);
  assert.deepEqual(asked.map((request) => request.permissionMode), ["auto", undefined]);
});
