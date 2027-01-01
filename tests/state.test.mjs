import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { shortTitle, State } from "../lib/state.ts";

const quiet = { activeBackgroundAgentCount: 0, activeBackgroundCommandCount: 0, activePlanModeCount: 0, activeWorkflowCount: 0 };
const system = { config: async () => ({ primaryHostId: "mac" }) };
const alone = { list: async () => [{ id: "mac", status: "connected" }] };
const model = (name) => ({ model: name, displayName: name, isDefault: true, supportedReasoningEfforts: [], defaultReasoningEffort: null });

test("providers that are not up yet are asked again, and one that falls silent keeps its models", async () => {
  const up = { claude: null, codex: null };
  let providers = [];
  const sdk = {
    projects: { list: async () => [] },
    providers: { list: async () => providers.map((id) => ({ id, displayName: id, available: true, capabilities: { permissionModes: ["accept-edits"] } })) },
    hosts: alone,
    system: { ...system, executionOptions: async ({ providerId }) => { if (!up[providerId]) throw new Error("not connected"); return { models: up[providerId] }; } },
    threads: { list: async () => [] },
  };
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => {});
  const look = async () => { await state.refresh(); return [state.complete, state.models.map(({ id }) => id).join(" ")]; };
  assert.deepEqual(await look(), [false, ""], "no provider yet");
  providers = ["claude", "codex"];
  up.codex = [model("sol")];
  assert.deepEqual(await look(), [false, "sol"], "one of two");
  up.claude = [model("opus")];
  assert.deepEqual(await look(), [true, "opus sol"], "asked again without waiting");
  up.codex = null;
  await state.refresh(true);
  assert.deepEqual([state.complete, state.models.map(({ id }) => id).join(" ")], [false, "opus sol"]);
});

test("a model whose levels its agent has not told yet is marked", async () => {
  const models = [{ ...model("neon"), reasoningDiscovery: "known" }, { ...model("hydrogen"), reasoningDiscovery: "unknown" }];
  const sdk = {
    projects: { list: async () => [] },
    providers: { list: async () => [{ id: "acp-antigravity", displayName: "Antigravity", available: true, capabilities: { permissionModes: ["accept-edits"] } }] },
    hosts: alone,
    system: { ...system, executionOptions: async () => ({ models }) },
    threads: { list: async () => [] },
  };
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => {});
  await state.refresh();
  assert.deepEqual(state.models.map(({ id, untold }) => [id, untold]), [["neon", false], ["hydrogen", true]]);
});

test("the agents may be on another machine than bb", async () => {
  const on = { mac: { codex: ["sol"] }, laptop: { claude: ["opus"], codex: ["sol", "luna"] }, slow: {}, asleep: { claude: ["old"] } };
  const sdk = {
    projects: { list: async () => [] },
    providers: { list: async ({ hostId = "mac" }) => { if (hostId === "slow") throw new Error("timeout"); return Object.keys(on[hostId]).map((id) => ({ id, displayName: id, available: true, capabilities: { permissionModes: [] } })); } },
    hosts: { list: async () => Object.keys(on).map((id) => ({ id, status: id === "asleep" ? "disconnected" : "connected" })) },
    system: { ...system, executionOptions: async ({ hostId = "mac", providerId }) => ({ models: on[hostId][providerId].map(model) }) },
    threads: { list: async () => [] },
  };
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => {});
  const models = () => state.models.map(({ id, hosts }) => `${id}: ${hosts}`);
  await state.refresh();
  assert.deepEqual([state.complete, models()], [true, ["sol: mac,laptop", "opus: laptop", "luna: laptop"]]);
  // None on the machine of bb.
  on.mac = {};
  await state.reload();
  assert.deepEqual([state.complete, models()], [true, ["opus: laptop", "sol: laptop", "luna: laptop"]]);
});

test("what an agent may be allowed to do is what it knows, up to the limit of the machine", async () => {
  const known = { claude: ["accept-edits", "auto", "full"], grok: ["full", "accept-edits"], pi: ["full"] }, limits = { mac: "full", laptop: "auto" };
  const last = { model: "opus", reasoningLevel: "high", permissionMode: "auto" };
  const sdk = {
    projects: {
      list: async () => ["used", "new"].map((id) => ({ id, name: id, kind: "standard", sources: [] })),
      newThreadExecution: async () => ({ providerId: "claude", model: "opus" }),
      defaultExecutionOptions: async ({ projectId }) => (projectId === "used" ? last : null),
    },
    providers: { list: async () => Object.entries(known).map(([id, permissionModes]) => ({ id, displayName: id, available: true, capabilities: { permissionModes } })) },
    hosts: { list: async () => Object.keys(limits).map((id) => ({ id, status: "connected" })) },
    system: { ...system, executionOptions: async ({ hostId = "mac", providerId }) => ({ models: [model(providerId)], permissionCeiling: limits[hostId] }) },
    threads: {
      list: async () => [],
      get: async () => ({ id: "thr", title: "Thread", projectId: "used", providerId: "grok", status: "idle", canEditMessages: true, environment: { hostId: "mac" } }),
      timeline: async () => ({ rows: [], timelinePage: { olderCursor: null } }),
      interactions: { list: async () => [] },
      queuedMessages: { list: async () => [] },
      defaultExecutionOptions: async () => last,
    },
  };
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => {});
  await state.refresh();
  assert.deepEqual(Object.fromEntries(state.models.map(({ id, modes }) => [id, modes])), {
    claude: { mac: ["accept-edits", "auto", "full"], laptop: ["accept-edits", "auto"] },
    grok: { mac: ["accept-edits", "full"], laptop: ["accept-edits"] },
    // It cannot do with less. Whether it may work there is for bb to say.
    pi: { mac: ["full"], laptop: ["full"] },
  });
  assert.deepEqual(state.projects.map(({ mode }) => mode), ["auto", null]);
  last.permissionMode = "accept-edits";
  await state.refreshLast();
  assert.deepEqual(state.projects.map(({ mode }) => mode), ["accept-edits", null], "changed in bb a moment ago");
  last.permissionMode = "auto";
  const { mode, modes } = await state.chat("thr");
  assert.deepEqual([mode, modes], ["auto", ["accept-edits", "full"]]);
});

test("a chat tells how full the head of its agent is, as far as the provider has said", async () => {
  const usage = { usedTokens: 86_400, modelContextWindow: 200_000, estimated: false };
  const sdk = {
    projects: { list: async () => [] },
    threads: {
      get: async () => ({ id: "thr", title: "Thread", projectId: "p", providerId: "claude", status: "idle", canEditMessages: true }),
      timeline: async () => ({ rows: [], timelinePage: { olderCursor: null }, contextWindowUsage: said }),
      interactions: { list: async () => [] }, queuedMessages: { list: async () => [] }, defaultExecutionOptions: async () => null,
    },
  };
  let said = usage;
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => {});
  assert.deepEqual((await state.chat("thr")).context, { share: 0.432, percent: 43, words: "86k of 200k", level: "soft" });
  said = null;
  assert.equal((await state.chat("thr")).context, null);
});

test("a tagged thread goes to bb with its title and its project", async () => {
  const row = (id, title, more) => ({ id, title, projectId: "p", visibility: "visible", archivedAt: null, parentThreadId: null, status: "idle", lastReadAt: 1, latestAttentionAt: 0, updatedAt: 1, activity: quiet, ...more });
  const sdk = {
    projects: { list: async () => [] },
    providers: { list: async () => [] },
    system, hosts: alone,
    threads: { list: async () => [row("thr_a", "weekly  stats"), row("thr_c", "child", { parentThreadId: "thr_a" })] },
  };
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => {});
  await state.refresh();
  assert.deepEqual(state.tags("@thread:thr_a, @thread:thr_c, @thread:thr_x"), [
    { start: 0, end: 13, resource: { kind: "thread", threadId: "thr_a", projectId: "p", label: "weekly stats" } },
    { start: 15, end: 28, resource: { kind: "thread", threadId: "thr_c", projectId: "p", label: "child" } },
  ]);
});

const old = 1_000_000;
const bbWith = (rows, more = {}) => {
  const sdk = { projects: { list: async () => [] }, providers: { list: async () => [] }, system, hosts: alone, threads: { list: async ({ includeHidden }) => rows.filter((row) => includeHidden || row.visibility === "visible"), ...more } };
  return new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => {});
};
const thread = (id, more) => ({ id, title: id, projectId: "p", visibility: "visible", archivedAt: null, parentThreadId: null, sourceThreadId: null, originKind: null, originPluginId: null, status: "idle", lastReadAt: 1, latestAttentionAt: 0, createdAt: 0, updatedAt: old, activity: quiet, ...more });
const side = (id, source, more) => thread(id, { title: null, visibility: "hidden", originKind: "fork", originPluginId: "psst", sourceThreadId: source, ...more });

test("side chats and child threads stand below their thread, and nothing else hidden is listed", async () => {
  const state = bbWith([
    thread("a"), thread("b", { updatedAt: old + 1 }), thread("child", { parentThreadId: "a" }), side("mine", "a"), side("bbs", "b", { originPluginId: "side-chat", title: "Why" }),
    side("empty", "b", { originPluginId: "side-chat", updatedAt: 500 }), side("lost", "gone"), side("inner", "mine"),
    thread("router", { visibility: "hidden", originPluginId: "psst" }), thread("orphan", { parentThreadId: "gone", updatedAt: 1 }), side("other", "a", { originPluginId: "workflows" }),
  ]);
  await state.refresh();
  assert.deepEqual(state.threads.map(({ id, parentId, side, title }) => [id, parentId, side, title]), [
    ["b", null, false, "b"], ["bbs", "b", true, "Why"],
    ["a", null, false, "a"], ["child", "a", false, "child"], ["mine", "a", true, "Side chat"], ["inner", "mine", true, "Side chat"],
    ["orphan", null, false, "orphan"],
  ]);
});

test("the window gets its list ready to draw, and the next one, too", async () => {
  const rows = [thread("a"), thread("b", { projectId: "q", updatedAt: old + 1 })];
  const state = bbWith(rows);
  await state.refresh();
  const snapshot = (order) => state.snapshot(1, { groupByProject: true }, { service: null, sparing: false }, [], null, order);
  const ids = (sections) => sections.map(({ id, rows }) => id + ":" + rows.map((row) => row.id));
  const { list } = snapshot();
  assert.deepEqual(ids(list.sections), ["q:b", "p:a"]);
  rows[0].status = "active";
  await state.refresh();
  assert.deepEqual(ids(snapshot(list.order).list.sections), ["q:b", "p:a"]);
  assert.deepEqual(ids(snapshot(list.order).fresh.sections), ["p:a", "q:b"]);
});

test("the first words name a side chat, and one that was never used goes when it is closed", async () => {
  const done = [];
  let rows = [{ kind: "system" }];
  let title = null;
  const state = bbWith([thread("a"), side("mine", "a")], {
    get: async ({ threadId }) => side(threadId, "a", { title }),
    update: async (change) => done.push(change),
    archive: async ({ threadId }) => done.push(threadId),
    timeline: async () => ({ rows, timelinePage: { olderCursor: null } }),
    queuedMessages: { list: async () => [] },
  });
  await state.refresh();
  await state.nameSide("a", "not a side chat");
  await state.nameSide("mine", "  why does\nit fail ");
  // Not listed yet, but named by the user already.
  title = "Mine";
  await state.nameSide("fresh", "words");
  await state.dropSide("mine");
  rows = [{ kind: "conversation" }];
  await state.dropSide("mine");
  state.stop();
  assert.deepEqual(done, [{ threadId: "mine", title: "why does it fail" }, "mine"]);
  assert.equal(shortTitle("one two three four", 12), "one two…");
});

test("another thread's message carries its name, also after the thread is gone", async () => {
  const names = { thr_a: "disk", thr_gone: null };
  const sdk = { threads: { get: async ({ threadId }) => { if (names[threadId]) return { id: threadId, title: names[threadId] }; throw Object.assign(new Error("gone"), { status: 404 }); } } };
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} } }, () => {});
  const letter = (threadId) => ({ parts: [], from: { threadId, title: "", event: "message" } });
  const items = [letter("thr_a"), letter("thr_gone"), { parts: [] }];
  await state.nameThreads(items);
  assert.deepEqual(items.map(({ from }) => from && [from.threadId, from.title]), [["thr_a", "disk"], [null, "Another thread"], undefined]);
});

test("what goes on in the background is told apart from the work of the agent", async () => {
  const state = bbWith([
    thread("watch", { activity: { ...quiet, activeBackgroundCommandCount: 1 } }), thread("flow", { activity: { ...quiet, activeWorkflowCount: 2 } }),
    thread("help", { status: "active", activity: { ...quiet, activeBackgroundAgentCount: 1 } }), thread("plan", { activity: { ...quiet, activePlanModeCount: 1 } }),
  ]);
  await state.refresh();
  assert.deepEqual(state.threads.map(({ id, status, background }) => [id, status, background]).sort(), [["flow", "idle", true], ["help", "running", true], ["plan", "idle", false], ["watch", "idle", true]]);
});

test("a watcher that ends without waking its agent is noticed, and a busy thread is not asked about", async () => {
  const rows = [thread("a", { activity: { ...quiet, activeBackgroundCommandCount: 1 } })], heard = {}, asked = [];
  let tasks = [{ itemId: "x" }], reads = 0;
  const sdk = {
    projects: { list: async () => [] }, providers: { list: async () => [] }, system, hosts: alone,
    threads: { list: async () => (reads++, rows), experimental_backgroundTasks: { list: async ({ threadId }) => (asked.push(threadId), { backgroundTasks: tasks }) } },
  };
  const state = new State({ pluginId: "psst", sdk, log: { warn() {} }, events: { on: (name, handler) => (heard[name] = handler) } }, () => {});
  state.listen();
  await state.refresh();
  const tell = async (status) => { heard["experimental_thread.events"]({ thread: { id: "a", status }, sequence: 1 }); await new Promise((done) => setTimeout(done, 260)); return [asked.length, reads]; };
  assert.deepEqual(await tell("active"), [0, 1]);
  assert.deepEqual(await tell("idle"), [1, 1], "nothing new");
  tasks = [];
  rows[0].activity = quiet;
  assert.deepEqual(await tell("idle"), [2, 2]);
  assert.equal(state.threads[0].background, false);
});

test("a project that Git keeps offers a copy of its own, on whatever machine it is, and a thread in one names its branch", async (t) => {
  const home = await mkdtemp(join(tmpdir(), "psst-state-"));
  t.after(() => rm(home, { recursive: true, force: true }));
  await mkdir(join(home, "repo", ".git"), { recursive: true });
  const project = (id, hostId, path) => ({ id, name: id, kind: "standard", sources: [{ isDefault: true, hostId, path }] });
  const projects = { list: async () => [project("repo", "mac", join(home, "repo")), project("plain", "mac", home), project("far", "other", "/w/repo"), project("bare", "other", "/w/bare"), project("asleep", "third", "/w/repo")], newThreadExecution: async () => null, defaultExecutionOptions: async () => null };
  const hosts = {
    ...alone,
    pathsExist: async ({ hostId, paths }) => {
      if (hostId === "third") throw new Error("Host is not connected");
      return { existence: Object.fromEntries(paths.map((path) => [path, path === "/w/repo/.git"])) };
    },
  };
  const threads = { list: async () => [thread("a", { projectId: "repo", environmentIsWorktree: true, environmentBranchName: "bb/tidy" }), thread("b", { projectId: "repo", environmentBranchName: "main" })] };
  const state = new State({ pluginId: "psst", sdk: { projects, threads, providers: { list: async () => [] }, system, hosts }, log: { warn() {} } }, () => {});
  await state.refresh();
  assert.deepEqual(state.projects.map(({ id, repo }) => [id, repo]), [["repo", true], ["plain", false], ["far", true], ["bare", false], ["asleep", false]]);
  assert.deepEqual(state.threads.map(({ id, worktree }) => [id, worktree]).sort(), [["a", "bb/tidy"], ["b", null]]);
});

test("alerts come from the threads started here, or from all that stand alone", () => {
  for (const all of [false, true]) {
    const told = [], on = {};
    const state = new State({ pluginId: "psst", sdk: {}, log: { warn() {} }, events: { on: (event, run) => (on[event] = run) } }, () => {}, () => all);
    state.schedule = () => {};
    state.listen();
    const say = (id, more) => on["thread.idle"]({ thread: thread(id, more), lastAssistantText: "Done" });
    say("mine", { originPluginId: "psst" });
    say("bbs");
    say("helper", { parentThreadId: "bbs" });
    say("hidden", { visibility: "hidden" });
    on["interaction.pending"]({ thread: thread("stuck", { parentThreadId: "bbs" }) });
    told.push(...state.alerts.map(({ threadId, kind }) => threadId + " " + kind));
    assert.deepEqual(told, all ? ["mine done", "bbs done", "stuck needs"] : ["mine done"]);
  }
});
