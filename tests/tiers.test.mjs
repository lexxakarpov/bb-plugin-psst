import assert from "node:assert/strict";
import { test } from "node:test";
import { registerHttp } from "../lib/http.ts";
import { State } from "../lib/state.ts";
import { tiersOf } from "../lib/tiers.ts";

const fast = { id: "fast", label: "Fast", description: "Costs more." }, faster = { id: "ultrafast", label: "Ultrafast" };
const provider = (serviceTiers, supportsServiceTier = true) => ({ capabilities: { supportsServiceTier, permissionModes: ["full"] }, serviceTiers });

test("how fast a model can be is what its provider declares, as far as the model has it", () => {
  const ids = (...asked) => tiersOf(...asked).map(({ id }) => id);
  const both = provider([{ id: "default", label: "Default" }, fast, faster]);
  assert.deepEqual(tiersOf(both), [{ id: "fast", label: "Fast", about: "Costs more." }, { id: "ultrafast", label: "Ultrafast", about: "" }], "the usual one is no choice of its own");
  assert.deepEqual(ids(both, {}), ["fast", "ultrafast"], "a model that says nothing has them all");
  assert.deepEqual(ids(both, { supportedServiceTiers: [] }), [], "one that has none");
  assert.deepEqual(ids(both, { supportedServiceTiers: [{ id: "ultrafast" }, { id: "fast" }, { id: "warp" }] }), ["fast", "ultrafast"], "in the order of the provider, and nothing it does not know");
  assert.deepEqual(tiersOf(both, { supportedServiceTiers: [{ id: "fast", label: "Turbo", description: "1.5 times" }] }), [{ id: "fast", label: "Turbo", about: "1.5 times" }], "in the words of the model");
  assert.deepEqual([ids(provider([fast], false)), ids(provider(undefined)), ids({ capabilities: {} })], [[], [], []]);
});

const model = (name, supportedServiceTiers) => ({ model: name, displayName: name, isDefault: true, supportedReasoningEfforts: [], defaultReasoningEffort: null, ...(supportedServiceTiers ? { supportedServiceTiers } : {}) });

async function setup() {
  const set = { allowed: undefined, runs: { model: "opus", serviceTier: "fast" }, hostId: "mac", last: { providerId: "claude", model: "opus", reasoningLevel: "high", permissionMode: "full", serviceTier: "fast" } };
  const providers = { mac: { claude: provider([fast]), pi: provider(undefined, false) }, laptop: { claude: provider([fast, faster]) } };
  const models = { claude: [model("opus", [{ id: "fast" }]), model("haiku", [])], pi: [model("pi")] };
  const kv = {}, sent = [];
  let told = 0;
  const sdk = {
    projects: {
      list: async () => ["used", "new"].map((id) => ({ id, name: id, kind: "standard", sources: [] })),
      newThreadExecution: async () => ({ providerId: "claude", model: "opus" }),
      defaultExecutionOptions: async ({ projectId }) => (projectId === "used" ? set.last : null),
    },
    providers: { list: async ({ hostId = "mac" }) => Object.entries(providers[hostId]).map(([id, one]) => ({ id, displayName: id, available: true, ...one })) },
    hosts: { list: async () => Object.keys(providers).map((id) => ({ id, status: "connected" })) },
    system: {
      config: async () => ({ primaryHostId: "mac", generalSettings: { steerActiveThreadOnEnter: true, ...(set.allowed === undefined ? {} : { allowFastServiceTier: set.allowed }) } }),
      executionOptions: async ({ providerId }) => ({ models: models[providerId], selectedOnlyModels: providerId === "claude" ? [model("old", [])] : [] }),
    },
    threads: {
      list: async () => [],
      get: async () => ({ id: "thr", title: "Thread", projectId: "used", providerId: "claude", status: "idle", canEditMessages: true, runtime: { displayStatus: "idle" }, environment: { hostId: set.hostId } }),
      timeline: async () => ({ rows: [], timelinePage: { olderCursor: null } }),
      interactions: { list: async () => [] },
      queuedMessages: { list: async () => [] },
      events: { list: async () => [] },
      defaultExecutionOptions: async () => ({ reasoningLevel: "high", permissionMode: "full", ...set.runs }),
      send: async (message) => void sent.push(message),
      editMessage: async (message) => void sent.push(message),
      spawn: async (request) => (sent.push(request), { id: "made" }),
    },
  };
  const storage = { kv: { get: async (key) => kv[key], set: async (key, value) => void (kv[key] = value) } };
  const routes = new Map(), bb = { pluginId: "psst", sdk, storage, http: { route: (_method, path, run) => routes.set(path, run) }, log: { warn() {} } };
  const state = new State(bb, () => told++);
  await state.refresh();
  const snapshot = () => state.snapshot(1, { groupByProject: true }, { service: null, sparing: false }, [], null, null);
  registerHttp(bb, { state, news: { bump: () => told++ }, seen() {} });
  const post = async (path, body) => (await routes.get(path)({ req: { url: "http://127.0.0.1" + path, header: (name) => ({ "x-bb-plugin-token": "t" })[name], json: async () => body }, json: (_, status = 200) => status }));
  return { set, state, snapshot, bb, kv, sent, post, told: () => told };
}

test("the window hears how fast each model can be, and how fast the last thread of a project was", async () => {
  const { set, state, snapshot, told } = await setup();
  const ids = () => Object.fromEntries(snapshot().models.map(({ id, tiers }) => [id, Object.fromEntries(Object.entries(tiers).map(([host, all]) => [host, all.map((tier) => tier.id).join()]))]));
  assert.deepEqual(ids(), { opus: { mac: "fast", laptop: "fast" }, haiku: { mac: "", laptop: "" }, pi: { mac: "" } });
  const speeds = () => snapshot().projects.map(({ speed }) => speed);
  assert.deepEqual(speeds(), [{ providerId: "claude", tier: "fast" }, null]);
  const before = told();
  await state.refreshLast();
  assert.equal(told(), before, "nothing new");
  set.last = { ...set.last, serviceTier: "default" };
  await state.refreshLast();
  assert.deepEqual([speeds()[0], told()], [{ providerId: "claude", tier: "default" }, before + 1], "changed in bb a moment ago");
  // The user has switched it off in bb for all threads.
  set.allowed = false;
  await state.refreshGeneral();
  assert.deepEqual([ids(), told()], [{ opus: { mac: "", laptop: "" }, haiku: { mac: "", laptop: "" }, pi: { mac: "" } }, before + 2]);
  assert.deepEqual((await state.chat("thr")).tiers, []);
  set.allowed = true;
  await state.refreshGeneral();
  assert.equal(ids().opus.mac, "fast", "and on again");
});

test("an open thread tells its speed, and those of the model it runs on", async () => {
  const { set, state } = await setup();
  const look = async (model, hostId = "mac") => {
    Object.assign(set, { runs: { ...set.runs, model }, hostId });
    const { tier, tiers, hostId: on } = await state.chat("thr");
    return [tier, tiers?.map(({ id }) => id) ?? null, on];
  };
  assert.deepEqual(await look("opus"), ["fast", ["fast"], "mac"]);
  assert.deepEqual(await look("haiku"), ["fast", [], "mac"]);
  assert.deepEqual(await look("old"), ["fast", [], "mac"], "bb offers it nowhere, and still knows it");
  assert.deepEqual(await look("unheard", "laptop"), ["fast", ["fast", "ultrafast"], "laptop"], "a model nobody knows has what its provider declares");
  assert.deepEqual(await look("opus", "asleep"), ["fast", null, "asleep"], "nobody knows");
});

test("the speed goes along with a message, sent or sent anew, and only if it was given", async () => {
  const { sent, post } = await setup();
  const message = { threadId: "thr", text: "hello" };
  for (const more of [{}, { serviceTier: "fast" }, { serviceTier: "default" }]) {
    assert.equal(await post("/send", { ...message, ...more }), 200);
    assert.equal(await post("/edit", { ...message, seq: 3, ...more }), 200);
  }
  assert.deepEqual(sent.map((request) => ["serviceTier" in request, request.serviceTier]), [[false, undefined], [false, undefined], [true, "fast"], [true, "fast"], [true, "default"], [true, "default"]]);
});

test("what was chosen for new threads is kept for each provider", async () => {
  const { state, snapshot, bb, kv, post, told } = await setup();
  await state.chosen.load();
  assert.deepEqual(snapshot().tiers, {});
  const before = told();
  assert.equal(await post("/speed", { providerId: "claude", tier: "fast" }), 200);
  assert.equal(await post("/speed", { providerId: "codex", tier: "ultrafast" }), 200);
  assert.equal(await post("/speed", { providerId: "claude", tier: "default" }), 200);
  assert.deepEqual([snapshot().tiers, told()], [{ claude: "default", codex: "ultrafast" }, before + 3]);
  assert.equal(await post("/speed", { providerId: "claude" }), 400);
  const later = new State(bb, () => {});
  await later.chosen.load();
  assert.deepEqual([later.chosen.all, kv.tiers], [{ claude: "default", codex: "ultrafast" }, { claude: "default", codex: "ultrafast" }]);
});
