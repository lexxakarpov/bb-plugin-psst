import assert from "node:assert/strict";
import { test } from "node:test";
import { answer as shape, answerAsk, askOf } from "../lib/asks.ts";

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
async function answer(row, given) {
  const calls = [];
  const interactions = { get: async () => row, ...Object.fromEntries(["respond", "resolve", "cancel"].map((name) => [name, async (args) => void calls.push([name, args])])) };
  await answerAsk({ sdk: { threads: { interactions } } }, "t1", "i1", shape.parse(given));
  return calls;
}
const target = { threadId: "t1", interactionId: "i1" };

test("a question Codex asks while it goes on working has its whole text, its options and room for an own answer", () => {
  const card = askOf(question);
  assert.deepEqual([card.kind, card.title, card.dismissible], ["questions", "", true]);
  assert.equal(card.questions[0].text, long);
  assert.deepEqual(card.questions.map(({ id, open, choices }) => [id, open, choices.map(({ id, label }) => [id, label])]), [
    ["question-1", true, [["option-1", "Ubuntu runs"], ["option-2", "Still installing"]]],
    ["question-2", true, []],
  ]);
});

test("its answers go back under the numbers bb gave the questions", async () => {
  const second = { picked: [], words: "No" };
  assert.deepEqual(await answer(question, { answers: { "question-1": { picked: ["option-2"] }, "question-2": second } }), [
    ["respond", { ...target, value: { answers: { "question-1": { selected: ["option-2"] }, "question-2": { selected: [], freeText: "No" } } } }],
  ]);
  assert.deepEqual(await answer(question, { dismiss: true }), [["cancel", target]]);
  for (const [first, says] of [
    [{ picked: ["option-3"] }, /does not have this choice/],
    [{ picked: ["option-1", "option-2"] }, /one answer only/],
    [{ picked: ["option-1"], words: "Both" }, /one answer only/],
    [{ picked: [] }, /no answer yet/],
  ]) await assert.rejects(answer(question, { answers: { "question-1": first, "question-2": second } }), says);
  await assert.rejects(answer(question, { answers: { "question-1": { picked: ["option-1"] }, "question-2": second, "question-3": second } }), /was not asked/);
});

test("Codex may be allowed an app for the session or for good, but not without the warning", async () => {
  const card = askOf(app);
  assert.deepEqual([card.kind, card.title, card.about], ["permission", "Allow Computer Use to use “Brave Browser”?", "High risk. Watch it closely."]);
  assert.deepEqual(card.choices.map(({ id }) => id), ["allow_for_session", "allow_always", "deny"]);
  const told = async (optionId) => (await answer(app, { choose: optionId }))[0][1].value;
  assert.deepEqual(await told("allow_for_session"), { action: "accept", persist: "session" });
  assert.deepEqual(await told("allow_always"), { action: "accept", persist: "always" });
  assert.deepEqual(await told("deny"), { action: "decline" });
  await assert.rejects(told("allow_once"), /not there/);
});

test("a tool call shows what it is called with, and says when that is not all", async () => {
  const card = askOf(tool);
  assert.deepEqual([card.title, card.about, card.detail, card.partial], ["Call create_task of bizik", "Allow it?\n\nMakes a task", "Title: Milk", true]);
  assert.deepEqual(card.choices.map(({ id }) => id), ["allow_once", "allow_for_session", "deny"]);
  assert.deepEqual((await answer(tool, { choose: "allow_once" }))[0][1].value, { action: "accept" });
});

test("a form of an MCP server connected to bb is filled in here, too", async () => {
  const row = {
    ...base,
    origin: { kind: "plugin", pluginId: "mcp-gateway", rendererId: "elicitation" },
    payload: { kind: "plugin", title: "Bizik is asking", data: { kind: "form", message: "Which list?", fields: [{ name: "list", title: "List", description: null, required: true, kind: "enum", options: [{ value: "a", label: "Home" }] }] } },
  };
  assert.deepEqual(askOf(row).questions.map(({ text, choices }) => [text, choices[0].label]), [["List", "Home"]]);
  assert.deepEqual(await answer(row, { answers: { list: { picked: ["a"] } } }), [["respond", { ...target, value: { action: "accept", content: { list: "a" } } }]]);
});

const secrets = {
  ...base,
  origin: { kind: "plugin", pluginId: "secrets", rendererId: "secret-request" },
  payload: { kind: "plugin", title: "Add secrets", data: { purpose: "Send the emails", destination: { kind: "dotenv", path: "/srv/app/.env", machine: "Studio" }, fields: [{ name: "MAIL_KEY", description: "Key of the mail service" }, { name: "MAIL_FROM", description: null }] } },
};

test("secrets an agent asks for are typed here, and bb gets them as its own form sends them", async () => {
  const card = askOf(secrets);
  assert.deepEqual([card.kind, card.title, card.detail, card.dismissible], ["secrets", "Send the emails", "/srv/app/.env on Studio", true]);
  assert.deepEqual(card.questions.map(({ id, text }) => [id, text]), [["MAIL_KEY", "Key of the mail service"], ["MAIL_FROM", ""]]);
  const values = { MAIL_KEY: " k'1 ", MAIL_FROM: "a@b.example" };
  assert.deepEqual(await answer(secrets, { secrets: values }), [["respond", { ...target, value: { values } }]]);
  assert.deepEqual(await answer(secrets, { dismiss: true }), [["cancel", target]]);
});

test("a secret that bb would refuse is refused here, and no message repeats it", async () => {
  for (const [values, says] of [
    [{ MAIL_KEY: "hidden" }, /^MAIL_FROM is empty\.$/],
    [{ MAIL_KEY: "hid\nden", MAIL_FROM: "x" }, /^MAIL_KEY must be a single line/],
    [{ MAIL_KEY: "hidden", MAIL_FROM: "x", OTHER: "y" }, /^Unknown secret\.$/],
  ]) await assert.rejects(answer(secrets, { secrets: values }), (error) => says.test(error.message) && !error.message.includes("hidden"));
  const refuses = { sdk: { threads: { interactions: { get: async () => secrets, respond: async () => { throw Error("bad value: hidden"); } } } } };
  await assert.rejects(answerAsk(refuses, "t1", "i1", { secrets: { MAIL_KEY: "hidden", MAIL_FROM: "x" } }), (error) => !error.message.includes("hidden"));
});

test("what only bb can show stays with bb", () => {
  const other = { ...base, origin: { kind: "plugin", pluginId: "bank", rendererId: "transfer" }, payload: { kind: "plugin", title: "Confirm the transfer", data: { fields: [] } } };
  assert.deepEqual([askOf(other).kind, askOf(other).title], ["elsewhere", "Confirm the transfer"]);
});

const approval = (subject, more) => ({ ...base, origin: { kind: "provider", providerId: "claude-code" }, payload: { kind: "approval", reason: null, availableDecisions: ["allow_once", "allow_for_session", "deny"], subject: { itemId: "x", ...subject }, ...more } });
const grant = { fileSystem: { read: [], write: ["/srv/app"] }, network: null };

test("a permission shows the command and why it is wanted, and a yes for the session has what bb offers for it", async () => {
  const row = approval({ kind: "command", command: "npm ci", cwd: null, actions: [], sessionGrant: grant }, { reason: "The packages are missing" }), card = askOf(row);
  assert.deepEqual([card.kind, card.title, card.about, card.detail, card.partial, card.dismissible], ["permission", "Run a command", "The packages are missing", "npm ci", false, false]);
  const told = async (choose) => (await answer(row, { choose }))[0];
  assert.deepEqual(await told("allow_once"), ["resolve", { ...target, resolution: { decision: "allow_once", grantedPermissions: null } }]);
  assert.deepEqual(await told("allow_for_session"), ["resolve", { ...target, resolution: { decision: "allow_for_session", grantedPermissions: grant } }]);
  assert.deepEqual(await told("deny"), ["resolve", { ...target, resolution: { decision: "deny" } }]);
  await assert.rejects(told("allow_always"), /not there/);
  await assert.rejects(answer(row, { dismiss: true }), /only be answered in bb/);
  await assert.rejects(answer({ ...row, status: "resolved" }, { choose: "deny" }), /answered already/);
});

test("access is told in words and granted as it was asked for, and changes to files are looked at in bb", async () => {
  const permissions = { fileSystem: { read: ["/a", "/b"], write: ["/c"] }, network: { enabled: true } }, row = approval({ kind: "permission_grant", toolName: null, permissions });
  assert.deepEqual([askOf(row).title, askOf(row).detail], ["Grant access", "Read /a, /b\nWrite /c\nUse the network"]);
  assert.deepEqual((await answer(row, { choose: "allow_once" }))[0][1].resolution.grantedPermissions, permissions);
  assert.equal(askOf(approval({ kind: "file_change", writeScope: null, sessionGrant: null })).partial, true);
});

test("a plan is approved or rejected, and a very long one is not sent whole", () => {
  const card = askOf(approval({ kind: "plan", plan: "x".repeat(230_000), planFilePath: null }, { availableDecisions: ["allow_once", "deny"] }));
  assert.deepEqual([card.kind, card.choices.map(({ label }) => label), card.partial, card.plan.length], ["plan", ["Approve", "Reject"], true, 200_001]);
});

test("a server gets each field of its form in the type it wants, within its limits", async () => {
  const field = (name, kind, more) => ({ name, title: name, description: null, required: false, kind, ...more });
  const row = { ...base, origin: { kind: "provider", providerId: "claude-code" }, payload: { kind: "provider-claude-code/mcp-elicitation", title: "", data: { kind: "form", message: "Order", fields: [
    field("count", "integer", { minimum: 1, maximum: 9 }), field("price", "number"), field("gift", "boolean"), field("name", "string", { maxLength: 5 }), field("tags", "multi_enum", { options: [{ value: "a", label: "A" }, { value: "b", label: "B" }], minItems: 2 }), field("rest", "string"),
  ] } } };
  const told = async (answers) => (await answer(row, { answers }))[0][1].value;
  const say = (words) => ({ picked: [], words }), pick = (...picked) => ({ picked });
  assert.deepEqual(await told({ count: say("3"), price: say("1.5"), gift: pick("false"), name: say("Mila"), tags: pick("a", "b"), rest: pick() }), { action: "accept", content: { count: 3, price: 1.5, gift: false, name: "Mila", tags: ["a", "b"] } });
  for (const wrong of [{ count: say("10") }, { count: say("2.5") }, { price: say("much") }, { name: say("Camilla") }, { tags: pick("a") }]) await assert.rejects(told(wrong), /does not fit/);
  await assert.rejects(told({ gift: say("maybe") }), /only one of its choices/);
  assert.deepEqual(await told({}), { action: "accept", content: {} });
});
