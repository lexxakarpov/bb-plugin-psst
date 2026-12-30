import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";

type Interactions = BbPluginApi["sdk"]["threads"]["interactions"];
/** What bb keeps of a question to the user until it is answered. */
type Row = Awaited<ReturnType<Interactions["get"]>>;
type Approval = Extract<Row["payload"], { kind: "approval" }>;

interface Choice {
  id: string;
  label: string;
  note: string;
}
export interface Question {
  id: string;
  text: string;
  choices: Choice[];
  /** More than one of the choices can be true. */
  several: boolean;
  optional: boolean;
  /** Words of one's own are an answer, too. */
  open: boolean;
}
/** What an agent wants from the user, as the window shows it. */
export interface Ask {
  id: string;
  /** `elsewhere`: only bb can show it. */
  kind: "permission" | "plan" | "questions" | "secrets" | "elsewhere";
  title: string;
  /** What there is to know before deciding, in plain words. */
  about: string;
  /** The command, the files, or whatever else it comes down to. */
  detail: string;
  plan: string;
  /** The ways to decide on a permission or a plan. */
  choices: Choice[];
  questions: Question[];
  dismissible: boolean;
  /** There is more to it than is shown here. */
  partial: boolean;
}

const words = z.string().trim().min(1).max(16_000);
const given = z.strictObject({ picked: z.array(z.string().max(4_000)).max(200), words: words.optional() });
type Given = z.infer<typeof given>;
export const answer = z.union([
  z.strictObject({ choose: z.string() }),
  z.strictObject({ answers: z.record(z.string(), given) }),
  z.strictObject({ secrets: z.record(z.string(), z.string()) }),
  z.strictObject({ dismiss: z.literal(true) }),
]);
export type Answer = z.infer<typeof answer>;

/** How bb is told what the user has decided. */
type Reply = (api: Interactions, at: { threadId: string; interactionId: string }) => Promise<unknown>;
const respond = (value: Parameters<Interactions["respond"]>[0]["value"]): Reply => (api, at) => api.respond({ ...at, value });
const resolve = (resolution: Parameters<Interactions["resolve"]>[0]["resolution"]): Reply => (api, at) => api.resolve({ ...at, resolution });
const cancel: Reply = (api, at) => api.cancel(at);

/** One thing an agent asks, and what each kind of answer to it means. An answer it has no word for cannot be given. */
interface Request extends Partial<Omit<Ask, "id" | "dismissible">> {
  choose?: (id: string) => Reply;
  fill?: (answers: Map<string, Given>) => Reply;
  keep?: (secrets: Record<string, string>) => Reply;
  dismiss?: Reply;
}

const DECISIONS = { allow_once: "Allow", allow_for_session: "Allow for session", allow_always: "Always allow", deny: "Deny" };
type Decision = keyof typeof DECISIONS;
const decisions = (ids: Decision[], names: Partial<typeof DECISIONS> = {}): Choice[] => ids.map((id) => ({ id, label: names[id] ?? DECISIONS[id], note: "" }));

const SHOWN = 24_000;
/** A window has no use for a megabyte of text. bb has all of it. */
function shorten(text: string, most = SHOWN) {
  return text.length > most ? { text: text.slice(0, most).replace(/[\uD800-\uDBFF]$/, "") + "…", cut: true } : { text, cut: false };
}

/** Whoever drew the form decides in which words it wants its answer. */
const from = (row: Row, pluginId: string, rendererId: string) =>
  row.origin?.kind === "plugin" && row.origin.pluginId === pluginId && row.origin.rendererId === rendererId;
const dataOf = <T>(row: Row, schema: z.ZodType<T>) => ("data" in row.payload ? (schema.safeParse(row.payload.data).data ?? null) : null);

// Permissions and plans: bb has a form of its own for them, whatever agent it is.

/** What the agent is about to do, in a few words, and with what. */
function deed(subject: Approval["subject"]): [title: string, detail: string] {
  switch (subject.kind) {
    case "plan":
      return ["Plan to review", ""];
    case "command":
      return ["Run a command", subject.command];
    case "file_change":
      return ["Change files", subject.writeScope ?? ""];
    case "tool_use":
      return [subject.tool, subject.presentation.detail ?? subject.presentation.title ?? ""];
    case "permission_grant": {
      const { fileSystem, network } = subject.permissions;
      const files = Object.entries({ Read: fileSystem?.read ?? [], Write: fileSystem?.write ?? [] }).filter(([, paths]) => paths.length);
      return [subject.toolName ?? "Grant access", [...files.map(([how, paths]) => `${how} ${paths.join(", ")}`), ...(network?.enabled ? ["Use the network"] : [])].join("\n")];
    }
  }
}
/** What a yes includes, the way bb's own window tells it. */
function granted(subject: Approval["subject"], decision: "allow_once" | "allow_for_session") {
  if (subject.kind === "permission_grant") {
    const { fileSystem, network } = subject.permissions;
    return { fileSystem, network: network?.enabled ? { enabled: true } : null };
  }
  return decision === "allow_for_session" && "sessionGrant" in subject ? subject.sessionGrant : null;
}
function approval({ payload }: Row): Request | null {
  if (payload.kind !== "approval") return null;
  const { subject, reason, availableDecisions } = payload;
  const [title, whole] = deed(subject);
  const detail = shorten(whole), plan = shorten(subject.kind === "plan" ? subject.plan : "", 200_000);
  return {
    kind: subject.kind === "plan" ? "plan" : "permission",
    title,
    about: reason ?? "",
    detail: detail.text,
    plan: plan.text,
    choices: decisions(availableDecisions, subject.kind === "plan" ? { allow_once: "Approve", deny: "Reject" } : {}),
    // The changes themselves are only in bb.
    partial: detail.cut || plan.cut || subject.kind === "file_change",
    choose: (id) => {
      const decision = availableDecisions.find((one) => one === id)!;
      return resolve(decision === "deny" ? { decision } : { decision, grantedPermissions: granted(subject, decision) });
    },
  };
}

// Codex asks in words of its own whether it may use an app, or call a tool of an MCP server.

const scopes = z.array(z.enum(["session", "always"]));
const codexAsks = z.discriminatedUnion("kind", [
  z.object({ kind: z.literal("computer_use"), message: z.string(), scopes, warning: z.string().nullable(), riskLevel: z.enum(["low", "high"]) }),
  z.object({
    kind: z.literal("tool_approval"),
    serverName: z.string(),
    message: z.string(),
    toolName: z.string().nullable(),
    toolDescription: z.string().nullable(),
    params: z.object({ label: z.string(), value: z.string() }).array(),
    omittedParamCount: z.number(),
    scopes,
  }),
]);
function codexPermission(row: Row): Request | null {
  const asked = row.payload.kind === "provider-codex/mcp-elicitation" ? dataOf(row, codexAsks) : null;
  if (!asked) return null;
  const lasting = { session: "allow_for_session", always: "allow_always" } as const;
  const shown = asked.kind === "computer_use"
    ? { title: asked.message, about: [asked.riskLevel === "high" && "High risk.", asked.warning].filter(Boolean).join(" ") }
    : {
        title: `Call ${asked.toolName ?? "a tool"} of ${asked.serverName}`,
        about: [asked.message, asked.toolDescription].filter(Boolean).join("\n\n"),
        detail: asked.params.map(({ label, value }) => `${label}: ${value}`).join("\n"),
        partial: asked.omittedParamCount > 0,
      };
  return {
    kind: "permission",
    ...shown,
    // An app is never allowed for a single time.
    choices: decisions([...(asked.kind === "computer_use" ? [] : (["allow_once"] as const)), ...(["session", "always"] as const).filter((scope) => asked.scopes.includes(scope)).map((scope) => lasting[scope]), "deny"]),
    choose: (id) => {
      const persist = (["session", "always"] as const).find((scope) => lasting[scope] === id);
      return respond(id === "deny" ? { action: "decline" } : persist ? { action: "accept", persist } : { action: "accept" });
    },
  };
}

// Questions with choices.

const choice = z.object({ label: z.string(), value: z.string(), description: z.string().default("") });
const askedOne = z.object({
  id: z.string(),
  prompt: z.string(),
  required: z.boolean().default(true),
  allowFreeText: z.boolean(),
  multiSelect: z.boolean(),
  options: choice.array().default([]),
});
const asked = z.object({ questions: askedOne.array().nonempty() });
/** Codex goes on working while such a question waits, and bb sends the answer on as a message. bb numbers them in its own form. */
const askedMeanwhile = z.object({
  questions: z.array(z.object({ title: z.string(), options: z.array(z.string()).nullish() })).nonempty(),
}).transform(({ questions }) => questions.map(({ title, options }, at): Question => ({
  id: `question-${at + 1}`,
  text: title,
  choices: (options ?? []).map((label, one) => ({ id: `option-${one + 1}`, label, note: "" })),
  several: false,
  optional: false,
  open: true,
})));
const said = (answers: Map<string, Given>) =>
  Object.fromEntries([...answers].map(([id, { picked, words }]) => [id, { selected: picked, ...(words && { freeText: words }) }]));

function questions(row: Row): Request | null {
  const own = row.payload.kind === "user_question";
  if (!own && !from(row, "ask-user-question", "ask-user-question") && !from(row, "provider-codex", "async-question")) return null;
  const list = (own ? asked.safeParse(row.payload).data : dataOf(row, asked))?.questions.map((one): Question => ({
    id: one.id,
    text: one.prompt,
    choices: one.options.map(({ value, label, description }) => ({ id: value, label, note: description })),
    several: one.multiSelect,
    optional: !one.required,
    open: one.allowFreeText,
  })) ?? dataOf(row, askedMeanwhile);
  if (!list) return null;
  return {
    kind: "questions",
    title: "",
    questions: list,
    fill: (answers) => own ? resolve({ kind: "user_answer", answers: said(answers) }) : respond({ answers: said(answers) }),
    ...(!own && { dismiss: cancel }),
  };
}

// Forms of MCP servers. Those of an agent ask through its provider, and those connected to bb through its gateway.

const limit = z.number().nullish();
const field = z.object({
  kind: z.enum(["string", "integer", "number", "boolean", "enum", "multi_enum"]),
  name: z.string(),
  required: z.boolean(),
  title: z.string(),
  description: z.string().nullable(),
  options: z.array(z.object({ label: z.string(), value: z.string() })).default([]),
  ...{ minimum: limit, minLength: limit, minItems: limit },
  ...{ maximum: limit, maxLength: limit, maxItems: limit },
});
type Field = z.infer<typeof field>;
const mcp = z.object({ message: z.string(), kind: z.literal("form"), fields: field.array() });
const MCP = ["provider-codex/mcp-elicitation", "provider-claude-code/mcp-elicitation"];
const YES = "true";

/** The answer in the type the server has asked for, and within its limits. */
function typed(field: Field, { picked, words }: Given) {
  const within = <T extends { min(value: number): T; max(value: number): T }>(type: T, min?: number | null, max?: number | null) => {
    const from = min == null ? type : type.min(min);
    return max == null ? from : from.max(max);
  };
  const text = words ?? picked[0];
  const read = (): z.ZodSafeParseResult<string | number | string[]> => {
    switch (field.kind) {
      case "integer":
        return within(z.coerce.number().int(), field.minimum, field.maximum).safeParse(text);
      case "number":
        return within(z.coerce.number(), field.minimum, field.maximum).safeParse(text);
      case "multi_enum":
        return within(z.array(z.string()), field.minItems, field.maxItems).safeParse(picked);
      default:
        return within(z.string(), field.minLength, field.maxLength).safeParse(text);
    }
  };
  if (field.kind === "boolean") return text === YES;
  const { data, error } = read();
  if (error) throw new Error(`“${field.title}” does not fit. ${error.issues[0].message}`);
  return data;
}
function form(row: Row): Request | null {
  const wanted = MCP.includes(row.payload.kind) || from(row, "mcp-gateway", "elicitation") ? dataOf(row, mcp) : null;
  if (!wanted) return null;
  return {
    kind: "questions",
    title: wanted.message,
    questions: wanted.fields.map((field) => ({
      id: field.name,
      text: field.description || field.title,
      choices: (field.kind === "boolean" ? [{ value: YES, label: "Yes" }, { value: "false", label: "No" }] : field.options).map(({ value, label }) => ({ id: value, label, note: "" })),
      several: field.kind === "multi_enum",
      optional: !field.required,
      open: field.kind === "string" || field.kind === "number" || field.kind === "integer",
    })),
    // What was skipped is left out.
    fill: (answers) => respond({ action: "accept", content: Object.fromEntries(wanted.fields.flatMap((field) => {
      const answer = answers.get(field.name);
      return answer && has(answer) ? [[field.name, typed(field, answer)!]] : [];
    })) }),
    dismiss: respond({ action: "cancel" }),
  };
}

// Keys and passwords. bb writes them into the file by itself, and the agent hears no more than their names.

const wantedSecrets = z.object({
  purpose: z.string().nullable(),
  destination: z.object({ path: z.string(), machine: z.string().optional() }),
  fields: z.object({ description: z.string().nullable(), name: z.string() }).array().nonempty(),
});
function secrets(row: Row): Request | null {
  const wanted = from(row, "secrets", "secret-request") ? dataOf(row, wantedSecrets) : null;
  if (!wanted) return null;
  const { path, machine } = wanted.destination, names = wanted.fields.map(({ name }) => name);
  return {
    kind: "secrets",
    title: wanted.purpose ?? undefined,
    detail: machine ? `${path} on ${machine}` : path,
    questions: wanted.fields.map(({ name, description }) => ({ id: name, text: description ?? "", choices: [], several: false, optional: false, open: true })),
    keep: (values) => {
      // What bb's own form lets through. No message has a word of a value in it: messages are logged.
      if (Object.keys(values).some((name) => !names.includes(name))) throw new Error("Unknown secret.");
      for (const name of names) {
        const value = Object.hasOwn(values, name) ? values[name] : "";
        if (!value) throw new Error(`${name} is empty.`);
        if (value.length > 16 * 1024 || /[\r\n\0]/.test(value)) throw new Error(`${name} must be a single line of at most 16 KB.`);
      }
      return (api, at) => respond({ values })(api, at).catch(() => {
        throw new Error("bb did not take the secrets. Open the thread in bb.");
      });
    },
    dismiss: cancel,
  };
}

/** The first one that knows the form reads it. */
function read(row: Row): Request {
  for (const reader of [approval, questions, codexPermission, secrets, form]) {
    const request = reader(row);
    if (request) return request;
  }
  return {};
}

export function askOf(row: Row): Ask {
  const { choose: _choose, fill: _fill, keep: _keep, dismiss, ...shown } = read(row);
  return {
    id: row.id,
    kind: "elsewhere",
    about: "",
    detail: "",
    plan: "",
    choices: [],
    questions: [],
    partial: false,
    ...shown,
    title: shown.title ?? ("title" in row.payload ? row.payload.title : "The agent asks you something"),
    dismissible: !!dismiss,
  };
}

const has = ({ picked, words }: Given) => picked.length > 0 || !!words;
/** bb hands an answer on as it is, so what does not fit the question goes no further than this. */
function fitting(questions: Question[], answers: Record<string, Given>) {
  const left = new Map(Object.entries(answers)), fits = new Map<string, Given>();
  for (const { id, text, choices, several, optional, open } of questions) {
    const answer = left.get(id) ?? { picked: [] }, picked = new Set(answer.picked);
    left.delete(id);
    if (!optional && !has(answer)) throw new Error(`“${text}” has no answer yet.`);
    if (!several && picked.size + (answer.words ? 1 : 0) > 1) throw new Error(`“${text}” takes one answer only.`);
    if (answer.words && !open) throw new Error(`“${text}” takes only one of its choices.`);
    for (const { id } of choices) picked.delete(id);
    if (picked.size) throw new Error(`“${text}” does not have this choice.`);
    fits.set(id, { ...answer, picked: [...new Set(answer.picked)] });
  }
  if (left.size) throw new Error("This question was not asked.");
  return fits;
}

export async function answerAsk(bb: BbPluginApi, threadId: string, interactionId: string, answer: Answer) {
  const api = bb.sdk.threads.interactions, at = { threadId, interactionId };
  const row = await api.get(at);
  if (row.status !== "pending") throw new Error("This has been answered already.");
  const request = read(row);
  let reply: Reply | undefined;
  if ("dismiss" in answer) reply = request.dismiss;
  else if ("secrets" in answer) reply = request.keep?.(answer.secrets);
  else if ("answers" in answer) reply = request.fill?.(fitting(request.questions ?? [], answer.answers));
  else if (request.choose) {
    if (!request.choices?.some(({ id }) => id === answer.choose)) throw new Error("This choice is not there.");
    reply = request.choose(answer.choose);
  }
  if (!reply) throw new Error("This can only be answered in bb.");
  await reply(api, at);
}
