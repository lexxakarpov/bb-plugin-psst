import assert from "node:assert/strict";
import { test } from "node:test";
import { inBackground } from "../lib/background.ts";
import { readStep, toChatItems } from "../lib/chat.ts";
import { splitMessage } from "../lib/parts.ts";
import { parseAliases, settingsPatch } from "../lib/settings.ts";

const base = { turnId: "t1", sourceSeqStart: 3, sourceSeqEnd: 4, startedAt: 0, completedAt: 0 };
const say = (id, role, text) => ({ ...base, id, kind: "conversation", role, text, turnRequest: role === "user" ? { status: "accepted" } : null });
const work = (id, workKind, rest) => ({ ...base, id, kind: "work", workKind, callId: "c" + id, status: "completed", ...rest });
const run = (id, command, rest) => work(id, "command", { command, description: null, activityIntents: [], ...rest });
const look = (id, ...activityIntents) => run(id, "sed", { activityIntents });
const read = (path) => ({ type: "read", name: "sed", path });
const note = (id, operationKind, rest) => ({ ...base, id, kind: "system", systemKind: "operation", operationKind, title: operationKind, detail: null, status: "completed", ...rest });
const thought = (id, status = "completed") => note(id, "reasoning", { reasoningId: "r" + id, status });
const brief = (items) => items.map(({ role, text, note, steps }) => (role === "work" ? [text, ...(note ? [note] : []), ...steps.map((step) => [step.verb, step.subject, step.note].filter(Boolean).join(" "))] : [role, text]));

test("the work before a message becomes one line named after what was done, as in bb", () => {
  const items = toChatItems([
    say("1", "user", "hello"),
    run("2", "ls\n-la", { completedAt: 1400 }), look("3", read("src/a.ts")), look("4", read("src/a.ts")), run("5", "npm test", { status: "error" }), thought("6"),
    work("7", "image-view", { path: "/x/p.png" }), work("8", "tool", { toolName: "Skill", presentation: { label: { pending: "Loading skill", completed: "Loaded skill" }, icon: { glyph: "Zap" }, title: "dataviz" } }),
    say("9", "assistant", "done"),
  ]);
  assert.deepEqual(brief(items), [
    ["user", "hello"],
    ["Ran 2 commands, explored 1 file, viewed 1 image, ran 1 tool", "1 error", "Ran ls -la 1s", "Read a.ts", "Ran npm test error", "Thought", "Viewed image p.png", "Loaded skill dataviz"],
    ["assistant", "done"],
  ]);
  assert.deepEqual(items[1].steps.map(({ icon }) => icon), ["Terminal", "FileText", "Terminal", "AiBrain01", "Eye", "Zap"]);
  assert.deepEqual(items[1].steps.map(({ more }) => !!more), [true, false, true, true, true, true]);
});

test("steps no message has followed yet are grouped by kind, and the last group is still going on", () => {
  const change = (id, path, kind) => work(id, "file-change", { change: { path, kind, movePath: null, diff: null, diffStats: { added: 2, removed: 1 } } });
  const rows = [run("1", "a"), run("2", "b"), change("3", "x/a.md", "add"), change("4", "x/b.md", "update"), note("5", "compaction", { title: "Context compacted", completedAt: 76_000 }), run("6", "c"), run("7", "d", { status: "pending" }), thought("8", "pending")];
  const lines = (end) => brief(toChatItems(rows, end));
  assert.deepEqual(lines("running"), [
    ["Ran 2 commands", "Ran a", "Ran b"], ["Edited 2 files", "Created a.md +2 −1", "Edited b.md +2 −1"], ["", "Context compacted 1m 16s"], ["Running 2 commands", "Ran c", "Running d"],
  ]);
  assert.deepEqual(lines("idle").at(-1)[0], "Ran 2 commands");
  assert.deepEqual(brief(toChatItems([run("1", "a"), look("2", read("b"))], "over")), [["Ran 1 command, explored 1 file", "Ran a", "Read b"]]);
});

test("a single step stands alone, a finished turn is opened up or can be opened, empty messages are dropped", () => {
  const items = toChatItems([
    { ...base, id: "t", kind: "turn", status: "completed", children: [run("1", "ls"), say("2", "assistant", "yes")] },
    say("3", "assistant", "   "),
    { ...base, id: "4", kind: "turn", status: "completed", completedAt: 187_000, children: null },
    { ...base, id: "5", kind: "system", systemKind: "error", title: "Failure", detail: "no\nnetwork" },
  ]);
  assert.deepEqual(brief(items), [["", "Ran ls"], ["assistant", "yes"], ["", "Worked for 3m 7s"], ["error", "Failure: no network"]]);
  assert.equal(items[2].steps[0].more, "turnId=t1&from=3&to=4");
});

test("a page of a timeline keeps all of its messages", () => {
  const items = toChatItems(Array.from({ length: 61 }, (_, i) => [run("r" + i, "a"), say("m" + i, "assistant", "x")]).flat(), "over");
  assert.deepEqual([items[0].id, items.length], ["r0", 122]);
});

test("an opened step brings what came out of it", async () => {
  const asked = [];
  const rows = [run("1", "npm test", { output: "ok\n\n" }), work("2", "file-change", { change: { path: "x/a.md", kind: "update", movePath: null, diff: "--- /dev/null\n+++ b/x/a.md\n+a", diffStats: { added: 1, removed: 0 } } }), work("3", "image-view", { path: "/x/p.png" }), thought("4")];
  rows[3].detail = "Thinking it over";
  const bb = { sdk: { threads: { timelineTurnSummaryDetails: async (query) => (asked.push(query), { rows }) } } };
  const open = async (index) => {
    const { command, output, diff, parts } = await readStep(bb, "thr", toChatItems([rows[index]])[0].steps[0].more);
    return [command, output, diff, ...parts.map((part) => part.text ?? part.path)];
  };
  assert.deepEqual(await open(0), ["npm test", "ok", false]);
  assert.deepEqual(await open(1), ["", "+a", true]);
  assert.deepEqual(await open(2), ["", "", false, "/x/p.png"]);
  assert.deepEqual(await open(3), ["", "", false, "Thinking it over"]);
  assert.deepEqual(asked[0], { threadId: "thr", turnId: "t1", sourceSeqStart: "3", sourceSeqEnd: "4", itemId: "c1" });
  assert.deepEqual(brief((await readStep(bb, "thr", "turnId=t1&from=3&to=4")).items), [["Ran 1 command, edited 1 file, viewed 1 image", "Ran npm test", "Edited a.md +1", "Viewed image p.png", "Thought"]]);
  await assert.rejects(readStep(bb, "thr", "turnId=t1&from=x&to=4"));
});

test("a tool shows what it was called with, a plan is there to be read, and a question tells what was answered", async () => {
  const plan = "# Move\n\n1. Copy";
  const rows = [
    work("1", "tool", { toolName: "Lookup", toolArgs: { query: "two\nlines", limits: { most: 2 } }, output: "" }),
    work("2", "tool", { toolName: "ExitPlanMode", toolArgs: { plan }, output: "Approved" }),
    work("3", "delegation", { toolName: "Agent", toolArgs: { prompt: "Look around" }, output: "" }),
    { ...work("4", "question", { interactionId: "i4", lifecycle: "answered", questions: [{ id: "q", prompt: "Which?", options: [{ value: "a", label: "One" }, { value: "b", label: "Two", description: "Later" }] }], answers: { q: { selected: ["b"], freeText: "Soon" } } }), callId: undefined },
  ];
  const asked = [];
  const bb = { sdk: { threads: { timelineTurnSummaryDetails: async (query) => (asked.push(query.itemId), { rows }) } } };
  const open = async (index) => readStep(bb, "thr", toChatItems([rows[index]])[0].steps[0].more);
  const blank = { command: "", input: "", output: "", diff: false, parts: [], items: [] };
  assert.deepEqual(await open(0), { ...blank, input: 'query: two\nlines\nlimits: {\n  "most": 2\n}' });
  assert.deepEqual(await open(1), { ...blank, output: "Approved", parts: [{ kind: "text", text: plan }] });
  assert.deepEqual(await open(2), { ...blank, input: "prompt: Look around" });
  assert.deepEqual(await open(3), { ...blank, parts: [{ kind: "text", text: "Which?\n\n- [ ] One\n- [x] Two: Later\n- [x] Soon" }] });
  // bb knows a question by its row only.
  assert.deepEqual(asked, ["c1", "c2", "c3", undefined]);
});

test("aliases and the switches the island may flip", () => {
  assert.deepEqual(parseAliases("moon = moonlab\n\nno sign\na=b=c\n = x"), [{ alias: "moon", project: "moonlab" }]);
  assert.equal(settingsPatch.safeParse({ sounds: false }).success, true);
  assert.equal(settingsPatch.safeParse({ router: "x/y" }).success, false);
});

test("pictures and inline pages are cut out of the text around them", () => {
  const image = (path, alt, source = "workspace") => ({ kind: "image", source, path, alt });
  const page = (patch) => ({ kind: "page", source: "workspace", path: "", html: null, height: null, ...patch });
  const text = (text) => ({ kind: "text", text });
  assert.deepEqual(splitMessage("Here:\n\n![RH](a/rh%20x.png) ![E](/abs/e.png)\n\nand that is all"), [text("Here:"), image("a/rh x.png", "RH"), image("/abs/e.png", "E", "absolute"), text("and that is all")]);
  assert.deepEqual(splitMessage('Before\n\n::inline-vis{source="thread-storage" file="m/a.html" height="300"}\n\nafter'),
    [text("Before"), page({ source: "thread-storage", path: "m/a.html", height: 300 }), text("after")]);
  assert.deepEqual(splitMessage("```inline-vis\n<b>1</b>\n```"), [page({ html: "<b>1</b>" })]);
  // A picture may be a link, and one with words beside it stays whole.
  assert.deepEqual(splitMessage("Look:\n\n[![Film](a.jpg)](https://e.com/film.mp4)\n\nNice."), [text("Look:"), { ...image("a.jpg", "Film"), link: "https://e.com/film.mp4" }, text("Nice.")]);
  assert.deepEqual(splitMessage("[![A](a.svg)](b.md) [![C](c.svg)](d.md)"), [{ ...image("a.svg", "A"), link: "b.md" }, { ...image("c.svg", "C"), link: "d.md" }]);
  assert.deepEqual(splitMessage("See [![A](a.png) the plan](b.md)."), [text("See [![A](a.png) the plan](b.md)."), image("a.png", "A")]);
  assert.deepEqual(splitMessage("- one ![x](https://e.com/x.png)\n- two"), [text("- one ![x](https://e.com/x.png)\n- two"), image("https://e.com/x.png", "x", "web")]);
  // Quoted source, an unfinished directive, a foreign one and an unsafe address stay text.
  for (const plain of ["`::inline-vis{file=\"a.html\"}`", "```\n::inline-vis{file=\"a.html\"}\n```", '::inline-vis{file="a.ht', "![x](javascript:alert)"]) {
    assert.deepEqual(splitMessage(plain), [text(plain)]);
  }
});

test("what is attached comes before the words, pictures first", () => {
  const plan = "-1--1798448170656-djjotz.pdf", notes = "notes-1798447874178-isyjp2.md";
  const attachments = { localImagePaths: ["a.png"], imageUrls: [], localFilePaths: [plan, notes], localFileDetails: [{ path: plan, name: "Report (1).pdf", sizeBytes: 5 }] };
  const [item] = toChatItems([{ ...say("1", "user", "have a look"), attachments }]);
  assert.deepEqual(item.parts, [
    { kind: "image", source: "attachment", path: "a.png", alt: "" },
    { kind: "file", path: plan, name: "Report (1).pdf", size: 5 },
    { kind: "file", path: notes, name: "notes.md", size: null },
    { kind: "text", text: "have a look" },
  ]);
  const [alone] = toChatItems([{ ...say("2", "user", ""), attachments: { ...attachments, localImagePaths: [] } }]);
  assert.deepEqual(alone.parts.map((part) => part.kind), ["file", "file"]);
});

test("what other threads write and what becomes of them has a sender, and bb's own news is one line", () => {
  const post = (initiator, text, rest) => ({ ...say("1", "user", text), threadId: "thr_me", initiator, senderThreadId: null, systemMessageKind: "unlabeled", systemMessageSubject: null, ...rest });
  const read = (...row) => toChatItems([post(...row)]).map(({ role, text, from, steps }) => (from ? [from.event, from.title, from.threadId, text] : [role, text, ...steps.map((step) => [step.verb, step.subject])]))[0];
  const helper = (kind, text) => read("system", "[bb system]\n\n@thread:thr_a " + text, { systemMessageKind: kind, systemMessageSubject: { kind: "thread", threadId: "thr_a", threadName: "disk" } });

  assert.deepEqual(read("agent", "[bb message from thread:thr_a]\n\nGo on **here**", { senderThreadId: "thr_a" }), ["message", "", "thr_a", "Go on **here**"]);
  assert.deepEqual(read("agent", "to myself", { senderThreadId: "thr_me" }), ["user", "to myself"]);
  // The user may quote bb.
  assert.deepEqual(read("user", "[bb system]\n\nwhat is this?"), ["user", "[bb system]\n\nwhat is this?"]);

  assert.deepEqual(helper("child-completed", "completed:\n\nReport\n\nand more"), ["done", "disk", "thr_a", "Report\n\nand more"]);
  assert.deepEqual(helper("child-failed", "failed: no space left.\n\nReview the thread before deciding next steps."), ["failed", "disk", "thr_a", "No space left."]);
  assert.deepEqual(helper("child-failed", "failed.\n\nReview the thread before deciding next steps."), ["failed", "disk", "thr_a", ""]);
  assert.deepEqual(helper("child-interrupted", "was interrupted because its host was removed.\n\nReview the thread before deciding next steps."), ["stopped", "disk", "thr_a", "Because its host was removed."]);
  assert.deepEqual(helper("child-needs-attention", "needs help.\nWhich branch?\n\nReview the blocker."), ["needs", "disk", "thr_a", "Which branch?"]);
  assert.deepEqual(helper("ownership-assigned", "is now a child of this thread."), ["work", "", ["disk is now a child of this thread.", ""]]);

  const batch = [{ threadId: "thr_a", status: "completed" }, { threadId: "thr_b", status: "failed" }];
  assert.deepEqual(read("system", "[bb system]\n\nChild thread updates:\n\n- @thread:thr_a completed.\n- @thread:thr_b failed.", { systemMessageKind: "child-outcome-batch", systemMessageSubject: { kind: "thread-batch", count: 2, outcomes: batch } }),
    ["failed", "2 threads", null, "- @thread:thr_a completed.\n- @thread:thr_b failed."]);
  assert.deepEqual(read("system", "[bb system]\n\nThis thread now runs in `/x/y`. Continue the task.", { systemMessageKind: "environment-directory-updated", systemMessageSubject: { kind: "directory", path: "/x/y" } }), ["work", "", ["Moved to", "/x/y"]]);
  assert.deepEqual(read("system", "[bb system]\n\nbb restarted while you were running `npm test`."), ["work", "", ["bb restarted while you were running `npm test`.", ""]]);
  const tool = (suppress) => read("system", "Your earlier look tool call has finished. Its result:\n\nok", { systemMessageKind: "tool-result-delivered", systemMessageSubject: { kind: "tool-call", toolName: "look", suppress } });
  assert.deepEqual([tool(false), tool(true)], [["work", "", ["Got the result of", "look"]], undefined]);
});

test("what goes on in the background is named after what it is for, the oldest first", () => {
  const task = (itemId, startedAt, rest) => ({ itemId, startedAt, stoppable: true, description: "wait\nfor it", workflowName: null, taskType: "local_bash", ...rest });
  const watcher = task("b", 20, { presentation: { label: { pending: "Running background command", completed: "Background command finished" }, icon: { glyph: "Terminal" }, title: "Keep waiting" } });
  const tasks = inBackground({ rows: [], activeWorkflows: [task("w", 30, { workflowName: "refactor", stoppable: false })], activeBackgroundCommands: [watcher, task("a", 10)] });
  assert.deepEqual(tasks, [
    { id: "a", title: "wait for it", startedAt: 10, stoppable: true },
    { id: "b", title: "Keep waiting", startedAt: 20, stoppable: true },
    { id: "w", title: "refactor", startedAt: 30, stoppable: false },
  ]);
  assert.deepEqual(inBackground({ notModified: true }), []);
});
