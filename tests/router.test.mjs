import assert from "node:assert/strict";
import { test } from "node:test";
import { findMessage, parseFound, parseRoute, routeMessage, routePrompt } from "../lib/route-prompt.ts";
import { parseChain, Router } from "../lib/router.ts";

const catalog = {
  projects: [{ id: "proj_a", name: "moonlab", aliases: ["мун"] }, { id: "proj_b", name: "tabata", aliases: [] }],
  models: [
    { providerId: "claude-code", providerName: "Claude", id: "opus", name: "Opus", isDefault: true, efforts: ["low", "high"], guarded: true },
    { providerId: "codex", providerName: "Codex", id: "luna", name: "Luna", isDefault: false, efforts: ["low"], guarded: true },
  ],
};
const heard = "сделай в мун лабе на опусе новую шапку, поехали";
const reply = (patch) => JSON.stringify({ project: "p1", project_words: "мун лабе", model: "m1", model_words: "опусе", effort: null, action: "send", action_words: "поехали", ...patch });

test("a good answer becomes ids and exact quotes", () => {
  assert.deepEqual(parseRoute("```json\n" + reply({ effort: "high" }) + "\n```", heard, catalog), {
    projectId: "proj_a", projectWords: "мун лабе", newProject: null, newProjectWords: null, providerId: "claude-code", model: "opus", modelWords: "опусе",
    effort: "high", action: "send", actionWords: "поехали", switchWords: null,
    threadWords: null, mentions: [], toWords: null, pick: null, pickWords: null,
    screens: 0, screenWords: null,
  });
});

test("requests for a screenshot are counted and quoted", () => {
  const said = "захвати экран и ещё один скриншот";
  const route = parseRoute(JSON.stringify({ action: "none", screens: 2, screen_words: "ещё один скриншот" }), said, catalog);
  assert.deepEqual([route.screens, route.screenWords], [2, "ещё один скриншот"]);
  assert.deepEqual([-1, 2.7, 500].map((screens) => parseRoute(JSON.stringify({ action: "none", screens }), said, catalog).screens), [0, 2, 9]);
});

test("a new project takes the place of a known one", () => {
  const said = "создай новый проект ромашка и сделай лендинг";
  const read = (patch) => parseRoute(JSON.stringify({ action: "none", project: "p1", ...patch }), said, catalog);
  const route = read({ new_project: "romashka", new_project_words: "создай новый проект ромашка и" });
  assert.deepEqual([route.projectId, route.newProject, route.newProjectWords], [null, "romashka", "создай новый проект ромашка и"]);
  for (const name of ["../etc", "/tmp", ".git", "a/b", "", "x".repeat(81)]) assert.equal(read({ new_project: name }).newProject, null, name);
});

test("whatever the model invents is dropped", () => {
  const route = parseRoute(reply({ project: "p9", model: "gpt-99", project_words: "нет такого", effort: "ultra" }), heard, catalog);
  assert.deepEqual([route.projectId, route.projectWords, route.model, route.modelWords], [null, null, null, null]);
  assert.equal(parseRoute(reply({ effort: "ultra" }), heard, catalog).effort, null);
  assert.equal(parseRoute(reply({ project_words: "мунлаб" }), heard, catalog).projectWords, null);
});

test("a command counts only at the very end", () => {
  assert.equal(parseRoute(reply({ action_words: "сделай" }), heard, catalog).action, "none");
  assert.equal(parseRoute(reply({}), heard + ".", catalog).action, "send");
});

test("commands and quotes work in any script and punctuation", () => {
  for (const [said, words] of [
    ["Fix the header, send it!", "send it"], ["¿Puedes arreglar el título? ¡Envíalo!", "Envíalo"], ["Виправ шапку… надсилай…", "надсилай"],
    ["ヘッダーを直して。送信して。", "送信して"], ["修复标题，发送吧！", "发送吧"], ["أصلح العنوان، أرسل؟", "أرسل"], ["शीर्षक ठीक करो, भेज दो।", "भेज दो"],
  ]) {
    const { action, actionWords } = parseRoute(JSON.stringify({ action: "send", action_words: words }), said, catalog);
    assert.deepEqual([action, actionWords], ["send", words], said);
    assert.equal(parseRoute(JSON.stringify({ action: "send", action_words: words }), said + " and then", catalog).action, "none", said);
  }
});

test("chatter and an empty object are not answers", () => {
  for (const text of ["", "Готово!", "{}", '{"action":"dance"}']) assert.equal(parseRoute(text, heard, catalog), null);
});

test("the prompt lists every project, alias and model", () => {
  const prompt = routePrompt(catalog);
  for (const part of ["p1 moonlab (also called: мун)", "p2 tabata", "m1 Claude: Opus [default], effort low/high", "m2 Codex: Luna"]) assert.ok(prompt.includes(part), part);
});

test("a task may name threads, and only in the words that were said", () => {
  const said = "напиши в тред минт в табате, что карта из треда мап готова";
  const read = (patch, inside) => parseRoute(JSON.stringify({ action: "none", ...patch }), said, catalog, inside);
  const both = [{ name: "минт", words: "тред минт в табате", to: true }, { name: "мап", words: "треда мап", to: false }];
  const toWords = "напиши в тред минт в табате, что";
  const { mentions, toWords: asks } = read({ threads: both, to_words: toWords });
  assert.deepEqual([mentions, asks], [both, toWords]);
  // In a thread it is the model that writes to another one.
  const inside = read({ threads: both, to_words: toWords }, true);
  assert.deepEqual([inside.mentions.map(({ to }) => to), inside.toWords], [[false, false], null]);
  assert.deepEqual(read({ threads: [{ name: "космос", words: "тред космос", to: true }], to_words: toWords }).mentions, []);
  assert.deepEqual(read({ threads: [{ name: "мап", words: "тред минт" }] }).mentions, [{ name: "мап", words: "мап", to: false }]);
  assert.deepEqual(read({ action: "open", thread_words: "минт", threads: both }).mentions, []);
  for (const threads of ["минт", [{ words: "минт" }], null]) assert.deepEqual(read({ threads }).mentions, []);
});

test("an answer to the launcher's question is a number and the words that gave it", () => {
  const said = "сделай как в треде минт второй";
  const read = (patch) => parseRoute(JSON.stringify({ action: "none", ...patch }), said, catalog);
  const picked = (patch) => (({ pick, pickWords }) => [pick, pickWords])(read(patch));
  assert.deepEqual(picked({ pick: 2, pick_words: "второй" }), [2, "второй"]);
  assert.deepEqual(picked({ pick: 0, pick_words: "второй" }), [0, "второй"]);
  assert.deepEqual(picked({ pick: null, pick_words: "второй" }), [null, null]);
  assert.deepEqual(picked({ pick: 2, pick_words: "третий" }), [null, null]);
  const shown = threads.slice(0, 2);
  assert.deepEqual(JSON.parse(routeMessage(said, undefined, undefined, { name: "минт", shown })), { heard: said, asked: { name: "минт", shown: ["1 mint | tabata", "2 mint | moonlab"] } });
});

test("the list of models tolerates spaces and rubbish", () => {
  assert.deepEqual(parseChain(" claude-code/a , codex/b,, nonsense"), ["claude-code/a", "codex/b"]);
  assert.deepEqual(parseChain(""), []);
});

const threads = [
  { id: "thr_a", title: "mint", projectId: "proj_b", projectName: "tabata" }, { id: "thr_b", title: "mint", projectId: "proj_a", projectName: "moonlab" }, { id: "thr_c", title: "map", projectId: "proj_b", projectName: "tabata" },
];

test("threads are named by short keys, and only real ones come back", () => {
  assert.deepEqual(JSON.parse(findMessage("минт", "открой минт", threads, ["thr_b", "gone"])), {
    find: "минт", heard: "открой минт", threads: ["t1 mint | tabata", "t2 mint | moonlab", "t3 map | tabata"], shown: ["t2"],
  });
  assert.deepEqual(parseFound('{"threads":["t2","t9","t1","t2"]}', threads), ["thr_b", "thr_a"]);
  assert.deepEqual(parseFound('{"threads":[]}', threads), []);
  assert.equal(parseFound("не нашёл", threads), null);
});

/** A stand-in for bb: `behave(model, turn)` returns the answer text, an Error to fail with, or null for silence. */
function fakeBb(behave, levels = {}) {
  const handlers = {}, threads = new Map(), log = { spawned: [], deleted: [], asked: [], kv: {} };
  const finish = (id) => setImmediate(() => {
    const thread = threads.get(id);
    if (!thread) return;
    const result = behave(thread.model, thread.turn++);
    if (result instanceof Error) handlers["thread.failed"]({ thread: { id }, error: result.message });
    else if (result === "ask") handlers["interaction.pending"]({ thread: { id } });
    else if (result !== null) handlers["thread.idle"]({ thread: { id }, lastAssistantText: result });
  });
  const bb = {
    log: { warn() {} },
    events: { on: (name, handler) => (handlers[name] = handler) },
    storage: { kv: { get: async (key) => log.kv[key], set: async (key, value) => void (log.kv[key] = value) } },
    sdk: { system: {
      executionOptions: async ({ selectedModel }) => {
        log.asked.push(selectedModel);
        if (!levels[selectedModel]) throw new Error("not connected");
        return { models: Object.entries(levels).map(([model, all]) => ({ model, supportedReasoningEfforts: all.map((reasoningEffort) => ({ reasoningEffort })) })) };
      },
    }, threads: {
      spawn: async (args) => {
        const id = "thr_" + (log.spawned.length + 1);
        log.spawned.push(args);
        threads.set(id, { model: args.model, turn: 0 });
        finish(id);
        return { id };
      },
      send: async ({ threadId }) => finish(threadId),
      stop: async () => {},
      delete: async ({ threadId }) => { threads.delete(threadId); log.deleted.push(threadId); },
    } },
  };
  return { bb, log, threads };
}
const make = (behave, chain = "claude-code/opus, codex/luna", known = catalog, levels) => {
  const fake = fakeBb(behave, levels);
  const router = new Router(fake.bb, { catalog: () => known, threads: () => threads, chain: () => chain, personalProject: () => "proj_personal" });
  router.listen();
  return { router, ...fake };
};
const good = (_model, turn) => (turn === 0 ? "{}" : reply({}));

test("one hidden thread answers every question", async () => {
  const { router, log } = make(good);
  const results = await Promise.all([router.route(heard), router.route(heard)]);
  assert.deepEqual(results.map(({ by, value }) => [by, value.projectId]), [["Opus", "proj_a"], ["Opus", "proj_a"]]);
  assert.equal(log.spawned.length, 1);
  assert.equal(log.spawned[0].visibility, "hidden");
  await router.stop();
  assert.deepEqual([log.deleted, log.kv["router-threads"]], [["thr_1"], []]);
});

test("a wanted thread takes a second question; without its name the project's threads are offered", async () => {
  const wants = (words) => (_model, turn) => ["{}", JSON.stringify({ action: "open", thread_words: words }), '{"threads":["t2","t1"]}'][turn];
  const named = make(wants("минт"));
  const both = async ({ router }, heard) => {
    const { value: route } = await router.route(heard);
    return [route.action, route.threadWords, (await router.find(heard, route)).value];
  };
  assert.deepEqual(await both(make(wants("минт")), "активируй тред минт"), ["open", "минт", ["thr_b", "thr_a"]]);
  assert.deepEqual(await both(make(wants(null)), "активируй тред"), ["open", null, []]);
  const inProject = make((_model, turn) => ["{}", '{"action":"open","project":"p2"}'][turn]);
  assert.deepEqual(await both(inProject, "открой тред в табате"), ["open", null, ["thr_a", "thr_c"]]);
});

for (const [name, bad] of [["errors", new Error("limit")], ["answers off the format", "Конечно, сделаю!"], ["starts asking for permissions", "ask"]]) {
  test(`when the first model ${name}, the second answers and the first rests`, async () => {
    const { router, log } = make((model, turn) => (model === "opus" ? (turn === 0 ? "{}" : bad) : good(model, turn)));
    assert.equal((await router.route(heard)).by, "Luna");
    assert.equal((await router.route(heard)).by, "Luna");
    assert.deepEqual(log.spawned.map(({ model }) => model), ["opus", "luna"]);
    assert.deepEqual(log.deleted, ["thr_1"]);
    await router.stop();
  });
}

test("when nobody can answer the reason is told instead of a guess", async () => {
  const { router } = make(() => new Error("лимит исчерпан"));
  assert.deepEqual(await router.route(heard), { value: null, by: null, reason: "Luna: лимит исчерпан" });
  assert.equal((await router.route(heard)).reason, "The models that read your words do not answer.");
  assert.match((await make(good, "").router.route(heard)).reason, /No model is chosen/);
  const none = { ...catalog, models: catalog.models.map((model) => ({ ...model, guarded: false })) };
  assert.match((await make(good, "nobody/x", none).router.route(heard)).reason, /no model that can read/);
});

test("without the models from the settings the default ones read, if they have to ask before they act", async () => {
  const models = [
    { ...catalog.models[0], providerId: "loose", guarded: false },
    { ...catalog.models[0], efforts: ["medium"] },
    { ...catalog.models[1] },
  ];
  const { router, log } = make(good, "nobody/x", { ...catalog, models });
  await router.warm();
  assert.deepEqual(log.spawned.map(({ providerId, model, reasoningLevel }) => [providerId, model, reasoningLevel]), [["claude-code", "opus", undefined]]);
  await router.stop();
});

test("a model whose levels are not told yet is asked for them, and reads without one if it does not say", async () => {
  const gemini = { providerId: "acp-antigravity", providerName: "Antigravity", id: "hydrogen", name: "Hydrogen", isDefault: false, efforts: [], untold: true, guarded: true };
  const run = async (levels) => {
    const { router, log } = make(good, "acp-antigravity/hydrogen", { ...catalog, models: [...catalog.models, gemini] }, levels);
    const { by } = await router.route(heard);
    await router.route(heard);
    await router.stop();
    return [by, log.asked, log.spawned.map(({ reasoningLevel }) => reasoningLevel)];
  };
  assert.deepEqual(await run({ neon: ["high"], hydrogen: ["low", "high"] }), ["Hydrogen", ["hydrogen"], ["low"]]);
  assert.deepEqual(await run({ hydrogen: [] }), ["Hydrogen", ["hydrogen"], [undefined]]);
  assert.deepEqual(await run({}), ["Hydrogen", ["hydrogen"], [undefined]]);
  // The others have told theirs with the list of models.
  const { router, log } = make(good);
  await router.route(heard);
  assert.deepEqual(log.asked, []);
  await router.stop();
});

test("nothing is asked until somebody needs an answer", async () => {
  const { router, log } = make(good);
  await router.start();
  assert.equal(log.spawned.length, 0);
});

test("threads left by a crashed run are erased on start", async () => {
  const { router, log } = make(good);
  log.kv["router-threads"] = ["thr_old"];
  await router.start();
  assert.deepEqual([log.deleted, log.kv["router-threads"]], [["thr_old"], []]);
});

test("in a thread only an outright request changes the model, and a message never gets a project", () => {
  const said = "переключись на опус и поправь шапку в мунлабе";
  const read = (patch) => parseRoute(JSON.stringify({ action: "none", project: "p1", new_project: "x", model: "m1", ...patch }), said, catalog, true);
  const { projectId, newProject, model, switchWords } = read({ switch_words: "переключись на опус и" });
  assert.deepEqual([projectId, newProject, model, switchWords], [null, null, catalog.models[0].id, "переключись на опус и"]);
  assert.equal(read({}).model, null);
  assert.equal(read({ switch_words: "чего не говорили" }).model, null);
  assert.equal(read({ action: "open", thread_words: "минт" }).projectId, catalog.projects[0].id);
  // Outside a thread nothing is switched.
  assert.equal(parseRoute(JSON.stringify({ action: "none", model: "m1", switch_words: "переключись" }), said, catalog).switchWords, null);
});

test("the model is told what works in the thread", () => {
  const { providerId, id } = catalog.models[0];
  assert.deepEqual(JSON.parse(routeMessage("привет", { providerId, model: id, effort: "high" }, catalog)), { heard: "привет", inside: "m1, effort high" });
  assert.deepEqual(JSON.parse(routeMessage("привет", { providerId, model: "gone", effort: null }, catalog)), { heard: "привет", inside: "gone, effort none" });
  assert.deepEqual(JSON.parse(routeMessage("привет")), { heard: "привет" });
});
