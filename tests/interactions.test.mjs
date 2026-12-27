import assert from "node:assert/strict";
import { test } from "node:test";
import { normalizeInteraction, respondToInteraction } from "../lib/interactions.ts";

const base = { id: "i1", threadId: "t1", status: "pending" };
const long = "SSH did not answer several times, not even before the key was checked. What does the panel of the provider show now? ".repeat(4).trim();
const question = {
  ...base,
  origin: { kind: "plugin", pluginId: "provider-codex", rendererId: "async-question" },
  payload: { kind: "plugin", title: long.slice(0, 160) + "…", data: { questions: [{ title: long, options: ["Ubuntu runs", "Still installing"] }, { title: "Anything else?", options: null }] } },
};
const codex = (data) => ({ ...base, origin: { kind: "provider", providerId: "codex" }, payload: { kind: "provider-codex/mcp-elicitation", title: "Allow?", data } });
const app = codex({ kind: "computer_use", serverName: "cua_repl", message: "Allow Computer Use to use “Brave Browser”?", app: { id: "com.brave.Browser", name: "Brave Browser", iconDataUrl: null }, scopes: ["session", "always"], warning: "Watch it closely.", riskLevel: "high" });
const tool = codex({ kind: "tool_approval", serverName: "bizik", message: "Allow it?", toolName: "create_task", toolDescription: "Makes a task", params: [{ name: "title", label: "Title", value: "Milk" }], omittedParamCount: 2, scopes: ["session"] });

/** Answers the card and returns what bb was told. */
async function answer(row, payload) {
  const calls = [];
  const interactions = { get: async () => row, ...Object.fromEntries(["respond", "resolve", "cancel"].map((name) => [name, async (args) => void calls.push([name, args])])) };
  await respondToInteraction({ sdk: { threads: { interactions } } }, "t1", "i1", payload);
  return calls;
}
const target = { threadId: "t1", interactionId: "i1" };

test("a question Codex asks while it goes on working has its whole text, its options and room for an own answer", () => {
  const card = normalizeInteraction(question);
  assert.deepEqual([card.kind, card.title, card.canCancel], ["question", "Question", true]);
  assert.equal(card.questions[0].prompt, long);
  assert.deepEqual(card.questions.map(({ id, allowOther, options }) => [id, allowOther, options.map(({ id, label }) => [id, label])]), [
    ["question-1", true, [["option-1", "Ubuntu runs"], ["option-2", "Still installing"]]],
    ["question-2", true, []],
  ]);
});

test("its answers go back under the numbers bb gave the questions", async () => {
  const answers = { "question-1": { selected: ["option-2"] }, "question-2": { selected: [], freeText: "No" } };
  assert.deepEqual(await answer(question, { action: "answers", answers }), [["respond", { ...target, value: { answers } }]]);
  assert.deepEqual(await answer(question, { action: "cancel" }), [["cancel", target]]);
  await assert.rejects(answer(question, { action: "answers", answers: { "question-1": { selected: ["option-3"] }, "question-2": { selected: [], freeText: "No" } } }), /Invalid answer option/);
  await assert.rejects(answer(question, { action: "answers", answers: { "question-1": { selected: ["option-1"] } } }), /unanswered/);
});

test("Codex may be allowed an app for the session or for good, but not without the warning", async () => {
  const card = normalizeInteraction(app);
  assert.deepEqual([card.kind, card.title, card.message], ["approval", "Allow Computer Use to use “Brave Browser”?", "High risk. Watch it closely."]);
  assert.deepEqual(card.options.map(({ id }) => id), ["allow_for_session", "allow_always", "deny"]);
  const told = async (optionId) => (await answer(app, { action: "decision", optionId }))[0][1].value;
  assert.deepEqual(await told("allow_for_session"), { action: "accept", persist: "session" });
  assert.deepEqual(await told("allow_always"), { action: "accept", persist: "always" });
  assert.deepEqual(await told("deny"), { action: "decline" });
  await assert.rejects(told("allow_once"), /unavailable/);
});

test("a tool call shows what it is called with, and says when that is not all", async () => {
  const card = normalizeInteraction(tool);
  assert.deepEqual([card.title, card.message, card.subtitle, card.previewTruncated], ["Call create_task of bizik", "Allow it?\n\nMakes a task", "Title: Milk", true]);
  assert.deepEqual(card.options.map(({ id }) => id), ["allow_once", "allow_for_session", "deny"]);
  assert.deepEqual((await answer(tool, { action: "decision", optionId: "allow_once" }))[0][1].value, { action: "accept" });
});

test("a form of an MCP server connected to bb is filled in here, too", async () => {
  const row = {
    ...base,
    origin: { kind: "plugin", pluginId: "mcp-gateway", rendererId: "elicitation" },
    payload: { kind: "plugin", title: "Bizik is asking", data: { kind: "form", message: "Which list?", fields: [{ name: "list", title: "List", description: null, required: true, kind: "enum", options: [{ value: "a", label: "Home" }] }] } },
  };
  assert.deepEqual(normalizeInteraction(row).questions.map(({ prompt, options }) => [prompt, options[0].label]), [["List", "Home"]]);
  assert.deepEqual(await answer(row, { action: "answers", answers: { list: { selected: ["a"] } } }), [["respond", { ...target, value: { action: "accept", content: { list: "a" } } }]]);
});

test("what only bb can show stays with bb", () => {
  const secrets = { ...base, origin: { kind: "plugin", pluginId: "secrets", rendererId: "secrets" }, payload: { kind: "plugin", title: "Add secrets", data: { fields: [] } } };
  assert.deepEqual([normalizeInteraction(secrets).kind, normalizeInteraction(secrets).title], ["generic", "Add secrets"]);
});
