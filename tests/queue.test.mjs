import assert from "node:assert/strict";
import { test } from "node:test";
import { experimental_BbHttpError as BbHttpError } from "@get-bb/plugin-sdk";
import { modeOf, onQueue, queueAction, toQueue } from "../lib/queue.ts";
import { State } from "../lib/state.ts";

const words = (text, rest) => ({ type: "text", text, mentions: [], ...rest });
const row = (id, rest = {}) => ({
  id, threadId: "thr", initiator: "user", senderThreadId: null, content: [words(id)], model: "m", reasoningLevel: "high", permissionMode: "full", serviceTier: "default",
  groupWithNext: false, sendAt: null, state: "waiting", waitingOn: { kind: "thread-busy" }, failureReason: null, payload: { kind: "inline" }, systemNotice: null, editable: true, createdAt: 5, updatedAt: 7, ...rest,
});
const around = { nameOf: (_kind, id) => ({ thr_a: "Weekly stats", thr_b: "Icons" })[id] ?? null, pluginName: (id) => ({ gate: "Quiet hours" })[id] ?? id, display: "active", asking: false };
const only = (rest, more) => toQueue([row("a", rest)], { ...around, ...more })[0];
const line = ({ text, at, after }) => [text, at === null ? "" : `<${at}>`, after].filter(Boolean).join(" ");

test("a message that only waits for its turn says nothing about it", () => {
  assert.deepEqual(only({ content: [words("Then  run\nthe tests")] }), {
    id: "a", title: { text: "Then run the tests", at: null, after: "" }, text: "Then  run\nthe tests", marks: [], files: [], from: null, waits: null, failed: false,
    sends: "now", moves: true, joined: false, going: false, updatedAt: 7,
  });
});

test("why a message is still there", () => {
  const retry = (reason, attempt = 2) => ({ payload: { kind: "retry", attempt, reason, retryOfTurnRequestId: "r" }, editable: false });
  const cases = [
    [{ waitingOn: { kind: "time" }, sendAt: 90, state: "scheduled" }, "Scheduled for <90>", "now"],
    [{ waitingOn: { kind: "turn-starting" } }, "Waiting for the turn to start", null],
    [{ waitingOn: { kind: "stopping" } }, "Goes when the agent has stopped", null],
    [{ waitingOn: { kind: "provisioning" } }, "Waiting for the environment", null],
    [{ waitingOn: { kind: "host-offline", hostName: "Studio" } }, "Waiting for Studio", null],
    [{ waitingOn: { kind: "interaction" } }, "Waiting for your reply", null],
    [{ waitingOn: { kind: "app-update" } }, "Goes after bb has restarted to update", null],
    [{ waitingOn: { kind: "plugin", pluginId: "gate", reason: "until 8:00" } }, "Held by Quiet hours · until 8:00", "now"],
    [{ waitingOn: { kind: "superseded" } }, "Not sent · a newer message was sent after it", "now"],
    [{ failureReason: "the machine is gone", state: "failed_exhausted" }, "The machine is gone", "now"],
    [{ ...retry("rate limit"), waitingOn: { kind: "time" }, sendAt: 90 }, "Rate limit · retrying at <90> · attempt 2", "now"],
    [{ ...retry("rate limit"), waitingOn: { kind: "plugin", pluginId: "gate", reason: "until 8:00" } }, "Rate limit · held by Quiet hours · until 8:00 · attempt 2", "now"],
    [{ ...retry("bb restarted", 1), waitingOn: { kind: "time" }, sendAt: 90 }, "Resuming at <90> · attempt 1", "now"],
  ];
  for (const [rest, text, sends] of cases) {
    const shown = only(rest);
    assert.deepEqual([line(shown.waits), shown.sends], [text, sends]);
  }
  assert.equal(only({ waitingOn: { kind: "turn-starting" } }, { display: "error" }).waits.text, "The turn did not start · goes with the next one");
  assert.deepEqual([only({ waitingOn: { kind: "time" }, sendAt: 90 }).waits.counts, only({ ...retry("x"), waitingOn: { kind: "time" }, sendAt: 90 }).waits.counts], [true, false]);
  assert.deepEqual([only({ failureReason: "x" }).failed, only({ waitingOn: { kind: "superseded" } }).failed], [true, false]);
  assert.deepEqual([only({ state: "claimed" })].map(({ waits, going, sends, moves }) => [waits, going, sends, moves]), [[null, true, null, false]]);
  assert.equal(line(only(retry("rate limit")).title), "Retry of the failed turn from <5>");
});

test("a message can go now unless the thread itself holds it", () => {
  assert.equal(only({}, { asking: true }).sends, null);
  assert.equal(only({}, { display: "waiting-for-host" }).sends, null);
  for (const display of ["provisioning", "starting"]) assert.equal(only({ waitingOn: { kind: "provisioning" } }, { display }).sends, "ready");
  assert.equal(only({}, { display: "idle" }).sends, "now");
});

test("what the queue calls its messages, and who has written them", () => {
  const image = { type: "localImage", path: "shot-1798447874178-isyjp2.png" }, file = { type: "localFile", path: "x/plan.md", name: "My plan.md", sizeBytes: 3 };
  assert.equal(only({ content: [words("See @thread:thr_a")] }).title.text, "See Weekly stats");
  assert.deepEqual([only({ content: [image] }).title.text, only({ content: [file] }).title.text, only({ content: [image, file] }).title.text], ["shot.png", "My plan.md", "2 files"]);
  assert.deepEqual(only({ content: [words("Look"), image, file] }).files, [{ kind: "image", source: "attachment", path: image.path, alt: "" }, { kind: "file", path: "x/plan.md", name: "My plan.md", size: 3 }]);
  const from = (senderThreadId, more) => only({ initiator: "agent", senderThreadId, ...more }).from;
  assert.deepEqual([from("thr_b"), from("thr_gone"), from("thr_b", { payload: { kind: "retry", attempt: 1, reason: "x" } }), only({}).from], ["Icons", "another thread", null, null]);
  // bb adds words for the agent alone.
  const hidden = only({ content: [words("Go on"), words("context", { visibility: "agent-only" })] });
  assert.deepEqual([hidden.title.text, hidden.text], ["Go on", "Go on"]);
});

test("only what the field can hold can be changed there", () => {
  assert.equal(only({ editable: false }).text, null);
  assert.equal(only({ state: "claimed" }).text, null);
  assert.equal(only({ content: [words("a"), { type: "image", url: "https://e.com/a.png" }] }).text, null);
  assert.equal(only({ content: [words("a".repeat(64_001))] }).text, null);
  assert.equal(only({ content: [words("a"), words(" "), words("b")] }).text, "a\n\nb");
});

test("news of bb are shown when they are stuck, and stay where they are", () => {
  const notice = (rest) => row("n", { initiator: "system", editable: false, systemNotice: { kind: "child-completed", subject: { kind: "thread", threadId: "thr_b", threadName: "Icons" } }, ...rest });
  assert.deepEqual(toQueue([notice({ waitingOn: null }), notice({ waitingOn: { kind: "time" }, sendAt: 9 })], around), []);
  const [stuck] = toQueue([notice()], around);
  assert.deepEqual([stuck.title.text, stuck.moves, stuck.text], ["Icons finished", false, null]);
});

test("messages that go together are shown together, as long as there is another one", () => {
  const joined = (rows) => toQueue(rows, around).map(({ joined }) => joined);
  assert.deepEqual(joined([row("a", { groupWithNext: true }), row("b"), row("c")]), [true, false, false]);
  assert.deepEqual(joined([row("a", { groupWithNext: true })]), [false]);
});

test("Enter follows the setting of bb, and ⌘Enter does the other thing", () => {
  const all = (display) => [[true, false], [true, true], [false, false], [false, true]].map(([steers, other]) => modeOf(display, steers, other).slice(0, 5));
  for (const display of ["active", "starting", "provisioning", "waiting-for-host"]) assert.deepEqual(all(display), ["steer", "queue", "queue", "steer"]);
  for (const display of ["idle", "error", "stopping", undefined]) assert.deepEqual(all(display), ["queue", "queue", "queue", "queue"]);
});

const queueWith = (rows, fails = {}) => {
  const asked = [];
  const told = (name, answer = {}) => async (args) => {
    asked.push([name, args]);
    if (fails[name]) throw new BbHttpError({ status: fails[name], message: "no", code: "invalid_request" });
    return answer;
  };
  const queuedMessages = { list: async () => rows, send: told("send"), delete: told("delete"), reorder: told("reorder"), update: told("update"), experimental_holdForEdit: told("hold", { leaseMs: 120_000 }), experimental_releaseEditHold: told("release") };
  const act = (action) => onQueue({ threads: { queuedMessages } }, queueAction.parse({ threadId: "thr", messageId: "a", ...action }), () => []);
  return { asked, act };
};
const at = { threadId: "thr", queuedMessageId: "a" };

test("each thing done to a message reaches bb as bb wants it", async () => {
  const { asked, act } = queueWith([row("a")]);
  await act({ do: "send", steer: false });
  await act({ do: "send", steer: true });
  await act({ do: "delete" });
  await act({ do: "move", previous: null, next: "b" });
  assert.deepEqual(await act({ do: "hold" }), { leaseMs: 120_000 });
  await act({ do: "release" });
  assert.deepEqual(asked, [
    ["send", { ...at, mode: "auto" }], ["send", { ...at, mode: "steer" }], ["delete", at],
    ["reorder", { ...at, previousQueuedMessageId: null, nextQueuedMessageId: "b" }], ["hold", at], ["release", at],
  ]);
});

test("a changed message keeps what was marked in it and the files it still has", async () => {
  const before = "/plan check @src/a.ts", mark = (word, resource) => ({ start: before.indexOf(word), end: before.indexOf(word) + word.length, resource });
  const image = { type: "localImage", path: "a.png", sourceProjectId: "p2" }, file = { type: "localFile", path: "b.md", name: "b.md" };
  const content = [words(before, { mentions: [mark("/plan", { kind: "command" }), mark("@src/a.ts", { kind: "path" })] }), image, file];
  const { asked, act } = queueWith([row("a", { content })]);
  assert.deepEqual(await act({ do: "change", updatedAt: 7, text: "read @src/a.ts", attachments: [{ type: "localImage", path: "a.png" }, { type: "localFile", path: "new.txt" }] }), { ok: true });
  assert.deepEqual(asked, [["update", { ...at, expectedUpdatedAt: 7, input: [words("read @src/a.ts", { mentions: [{ start: 5, end: 14, resource: { kind: "path" } }] }), image, { type: "localFile", path: "new.txt" }] }]]);
  assert.throws(() => queueAction.parse({ do: "change", threadId: "thr", messageId: "a", updatedAt: 7, text: " ", attachments: [] }), "an empty one");
});

test("a message that has gone meanwhile is no error, and one that was changed elsewhere is", async () => {
  const change = { do: "change", updatedAt: 7, text: "x" };
  assert.deepEqual(await queueWith([]).act(change), { gone: true });
  assert.deepEqual(await queueWith([row("a")], { update: 404 }).act(change), { gone: true });
  await assert.rejects(queueWith([row("a")], { update: 409 }).act(change));
  for (const status of [404, 409]) assert.deepEqual(await queueWith([], { hold: status }).act({ do: "hold" }), { gone: true });
  await assert.rejects(queueWith([], { hold: 500 }).act({ do: "hold" }), "bb does not answer: the message is still held");
  assert.deepEqual(await queueWith([], { delete: 404 }).act({ do: "delete" }), { gone: true });
  await assert.rejects(queueWith([], { send: 409 }).act({ do: "send", steer: false }));
});

test("the chat has the queue with the names in it, and bb's setting is read again when it matters", async () => {
  let steers = true, told = 0;
  const thread = { id: "thr", title: "Thread", projectId: "p", providerId: "x", status: "active", canEditMessages: true, runtime: { displayStatus: "active" } };
  const sdk = {
    projects: { list: async () => [] }, providers: { list: async () => [] }, hosts: { list: async () => [] },
    system: { config: async () => ({ primaryHostId: "mac", generalSettings: { steerActiveThreadOnEnter: steers } }) },
    plugins: { list: async () => ({ plugins: [{ id: "gate", name: "Quiet hours" }] }) },
    threads: {
      list: async () => [], get: async ({ threadId }) => (threadId === "thr" ? thread : { ...thread, id: threadId, title: "Hidden one" }),
      timeline: async () => ({ rows: [], timelinePage: { olderCursor: null } }), interactions: { list: async () => [] }, defaultExecutionOptions: async () => null,
      queuedMessages: { list: async () => [row("a", { content: [words("Ask @thread:thr_h")], initiator: "agent", senderThreadId: "thr_s" }), row("b", { waitingOn: { kind: "plugin", pluginId: "gate", reason: "night" } })] },
    },
  };
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => told++);
  const [first, second] = (await state.chat("thr")).queue;
  assert.deepEqual([first.title.text, first.from, second.waits.text], ["Ask Hidden one", "Hidden one", "Held by Quiet hours · night"]);
  assert.equal(await state.choices.refreshGeneral(), true);
  assert.equal(told, 0);
  steers = false;
  assert.deepEqual([await state.choices.refreshGeneral(), told, state.choices.steers], [false, 1, false]);
});
