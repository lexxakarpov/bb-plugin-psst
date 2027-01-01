import assert from "node:assert/strict";
import { test } from "node:test";
import { toChatItems } from "../lib/chat.ts";
import { commandsOf, commandsQuery, findCommands, findPaths, pathsQuery } from "../lib/hints.ts";
import { createThread } from "../lib/http.ts";
import { linkPaths, mark, mentionsIn } from "../lib/mentions.ts";
import { onQueue, toQueue } from "../lib/queue.ts";

const skill = (name, more) => ({ name, source: "skill", origin: "user", description: `About\n  ${name}`, argumentHint: null, submitOnSelect: false, ...more });
const builtin = (name) => skill(name, { source: "command", origin: "builtin", submitOnSelect: true });
const both = [{ kind: "skills", trigger: "/" }, { kind: "skills", trigger: "$" }];
const plan = { kind: "plan", command: { trigger: "/", name: "plan", trailingText: " " } };
const offered = (commands) => commands.map(({ name, signs }) => signs.join("") + name);

test("a “/” offers all there is, a “$” only skills, and a new thread has nothing to forget yet", () => {
  const listed = [skill("review"), skill("tidy", { source: "command", origin: "project", argumentHint: "[file]" }), builtin("clear"), builtin("compact")];
  const there = commandsOf([...both, plan], listed, [skill("review"), skill("login", { source: "command" })]);
  assert.deepEqual(offered(there), ["/plan", "/login", "/$review", "/tidy", "/clear", "/compact"]);
  assert.deepEqual(there[2], { name: "review", about: "About review", hint: null, source: "skill", origin: "user", way: null, signs: ["/", "$"], goes: false });
  assert.deepEqual([there[0].way, there[3].hint, there[4].goes], ["plan", "[file]", true]);
  assert.deepEqual(offered(commandsOf([...both, plan], listed, null)), ["/plan", "/$review", "/tidy"]);
  assert.deepEqual(commandsOf([], listed, []), [], "its provider offers nothing of the kind");
  assert.deepEqual(offered(commandsOf([{ kind: "skills", trigger: "$" }, plan], listed, null)), ["$review"]);
  assert.deepEqual(offered(commandsOf([...both, plan], [skill("plan", { source: "command" })], null)), ["/plan"], "once");
});

const known = { actionsOf: () => both, isPersonal: (id) => id === "mine", hostOf: () => "laptop", toldIn: () => [] };
test("commands are those of the place the message goes to", async () => {
  const asked = [];
  const sdk = {
    threads: { get: async () => ({ projectId: "p", providerId: "codex", environmentId: "env" }) },
    projects: { commands: async ({ signal: _signal, ...query }) => (asked.push(query), { commands: [skill("review")] }) },
  };
  for (const where of [{ threadId: "thr" }, { projectId: "p", providerId: "codex" }, { projectId: "mine", providerId: "codex", model: "m" }]) {
    assert.deepEqual(offered(await findCommands(sdk, commandsQuery.parse(where), known)), ["/$review"]);
  }
  assert.deepEqual(asked, [{ projectId: "p", provider: "codex", environmentId: "env" }, { projectId: "p", provider: "codex" }, { projectId: "mine", provider: "codex", hostId: "laptop" }]);
});

test("files and folders come from everywhere the agent works, the best ones first", async () => {
  const entry = (path, score, kind = "file", more) => ({ kind, path, name: path.split("/").at(-1), score, positions: [], ...more });
  const main = [entry("src/app.ts", 5), entry("app", 5, "directory"), ...Array.from({ length: 9 }, (_, i) => entry(`old/app${i}`, 1))];
  const places = async ({ folders }) => ({ paths: folders === "main" ? main : [entry("lib/app.ts", 7, "file", { folderPath: "/work/other/" })] });
  const sdk = {
    threads: { get: async () => ({ environmentId: "env" }), storagePaths: async () => ({ paths: [entry("app.log", 5)] }) },
    environments: { paths: places }, projects: { paths: places },
  };
  const found = await findPaths(sdk, { threadId: "thr", query: "app" }, known);
  assert.deepEqual(found.slice(0, 4), [
    { path: "/work/other/lib/app.ts", name: "app.ts", folder: false, stored: false },
    { path: "app", name: "app", folder: true, stored: false },
    { path: "src/app.ts", name: "app.ts", folder: false, stored: false },
    { path: "app.log", name: "app.log", folder: false, stored: true },
  ]);
  assert.equal(found.length, 8);
  assert.equal((await findPaths(sdk, { projectId: "p", query: "app" }, known)).some(({ stored }) => stored), false);
  assert.deepEqual(await findPaths(sdk, { projectId: "mine", query: "app" }, known), [], "a task without a project has no folder yet");
  const broken = { ...sdk, environments: { paths: async () => { throw new Error("the machine is asleep"); } } };
  assert.deepEqual((await findPaths(broken, { threadId: "thr", query: "app" }, known)).map(({ path }) => path), ["app.log"]);
  assert.equal(pathsQuery.safeParse({ threadId: "thr", query: " " }).success, false, "nothing is looked for without a word");
});

const command = (name, trigger = "/") => ({ text: trigger + name, resource: { kind: "command", trigger, name, source: "skill", origin: "user", label: name, argumentHint: null } });
const path = (path, entryKind = "file", source = "workspace") => ({
  text: `@${source === "workspace" ? "" : "thread-storage:"}${path}${entryKind === "directory" ? "/" : ""}`,
  resource: { kind: "path", source, entryKind, path, label: path.split("/").at(-1) },
});
const marked = (text, marks, tags = []) => mentionsIn(text, tags, marks).map(({ start, end, resource }) => [text.slice(start, end), resource.label]);

test("bb learns of what was picked, wherever it still stands in the message", () => {
  const marks = [command("review"), command("review-all"), path("src", "directory"), path("src/app.ts"), path("run.log", "file", "thread-storage"), command("tidy", "$")];
  for (const one of marks) assert.deepEqual(mark.parse(one), one);
  const text = "/review @src/app.ts:12, then (/review-all) in @src/ and $tidy. See @thread-storage:run.log";
  assert.deepEqual(marked(text, marks), [["/review", "review"], ["@src/app.ts", "app.ts"], ["/review-all", "review-all"], ["@src/", "src"], ["$tidy", "tidy"], ["@thread-storage:run.log", "run.log"]]);
  assert.deepEqual(marked("/review-it, a/review, /reviews, /review/it, /review:it, @src/b.ts, @src/app.tsx, @src/app.ts.bak", marks), []);
  const tag = { start: 0, end: 8, resource: { kind: "thread", threadId: "t", label: "Tag" } };
  assert.deepEqual(marked("/review /review", marks, [tag]), [["/review ", "Tag"], ["/review", "review"]], "never over a tag");
  for (const wrong of [{ ...marks[0], more: 1 }, { text: "/review", resource: { kind: "thread", threadId: "t", label: "x" } }]) assert.equal(mark.safeParse(wrong).success, false);
});

test("what was picked goes along with a new thread and with a changed message", async () => {
  const asked = [];
  const bb = { sdk: { threads: { spawn: async (request) => (asked.push(request.input), { id: "thr" }) } } };
  const state = { choices: { projects: [{ id: "repo", personal: false, hostId: "mac" }], models: [] }, tags: () => [], schedule() {} };
  const mentions = [{ start: 0, end: 5, resource: command("plan").resource }];
  await createThread(bb, state, { projectId: "repo", text: "/plan it", attachments: [], marks: [command("plan")] });
  assert.deepEqual(asked[0], [{ type: "text", text: "/plan it", mentions }]);

  const rows = [{ id: "a", content: [{ type: "text", text: "do it", mentions: [] }] }];
  const sdk = { threads: { queuedMessages: { list: async () => rows, update: async ({ input }) => void asked.push(input) } } };
  await onQueue(sdk, { do: "change", threadId: "thr", messageId: "a", updatedAt: 1, text: "/plan it", attachments: [], marks: [command("plan")] }, () => []);
  assert.deepEqual(asked[1], [{ type: "text", text: "/plan it", mentions }]);
});

test("a message the user takes back still has what was picked for it", () => {
  const text = "  /review @src/__init__.py and @docs/ and @thread-storage:my_run_.log";
  const marks = [command("review"), path("src/__init__.py"), path("docs", "directory"), path("my_run_.log", "file", "thread-storage")];
  const mentions = [...mentionsIn(text, [], marks), { start: 0, end: 2, resource: { kind: "plugin", label: "x" } }];
  const row = { id: "m", kind: "conversation", role: "user", initiator: "user", text, mentions, turnId: "t", sourceSeqStart: 7, sourceSeqEnd: 7, startedAt: 0, turnRequest: { kind: "message", status: "accepted", isGrouped: false } };
  const [item] = toChatItems([row]);
  assert.deepEqual(item.marks, marks);
  assert.equal(item.text, text.trim());
  assert.equal(item.parts[0].text, "/review [@\\_\\_init\\_\\_.py](src/__init__.py) and [@docs](docs) and **@my\\_run\\_.log**", "a file opens with a click, and its name is no markup");
  const odd = path("a (b)#1?.md");
  assert.equal(linkPaths(odd.text, mentionsIn(odd.text, [], [odd])), "[@a (b)\\#1?.md](a%20%28b%29%231%3f.md)");
  const waiting = { id: "a", initiator: "user", content: [{ type: "text", text, mentions }], payload: { kind: "inline" }, systemNotice: null, failureReason: null, waitingOn: null, state: "waiting", editable: true };
  assert.deepEqual(toQueue([waiting], { nameOf: () => null, pluginName: (id) => id, display: "active", asking: false })[0].marks, marks);
});
