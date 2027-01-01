import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";
import { givenName } from "./attachments.ts";
import { letterOf, type Sender } from "./letters.ts";
import { linkPaths, type Mark, marksOf } from "./mentions.ts";
import { type ChatPart, splitMessage } from "./parts.ts";
import { concept, foldedTurn, oneLine, type Row, type Step, summary, type System, toSteps, troubles, type Work } from "./steps.ts";

/** Turns bb's timeline into the short list of bubbles the island draws. */
export interface ChatItem {
  id: string;
  role: "user" | "assistant" | "work" | "error";
  /** For work: what a group of steps is called. Empty: the steps are shown as they are. */
  text: string;
  /** The message itself: text, pictures and inline pages. Empty for work and errors. */
  parts: ChatPart[];
  steps: Step[];
  note: string;
  pending: boolean;
  /** A message the user has not written. */
  from?: Sender;
  /** One the user can still change: the number bb knows it by. */
  edit?: number;
  /** What was picked for it from a list. */
  marks?: Mark[];
  /** It came while the agent was at work, and bb cannot take an agent back to the middle of its turn. */
  midway?: true;
}

const MAX_TEXT = 24_000;
/** How long a message from the island can be. */
export const MAX_MESSAGE = 64_000;
const blank = { text: "", parts: [], steps: [], note: "", pending: false };

/** Finished thoughts and ordinary work go into groups; questions, permissions and system notes stand alone. */
function groupable(row: Work | System) {
  if (row.kind === "system") return row.systemKind === "operation" && row.operationKind === "reasoning" && row.status === "completed";
  return !["approval", "question", "workflow"].includes(row.workKind);
}
const alone = (row: Work | System): ChatItem => ({ ...blank, id: row.id, role: "work", steps: toSteps([row]), pending: row.status === "pending" });
function group(rows: (Work | System)[], active: boolean): ChatItem {
  if (rows.length === 1) return alone(rows[0]!);
  const pending = rows.some((row) => row.status === "pending");
  return { ...blank, id: "group:" + rows[0]!.id, role: "work", text: summary(rows, active), steps: toSteps(rows), note: troubles(rows), pending };
}

/** Work followed by a message is one group. */
const closed = (rows: (Work | System)[]) => (rows.some((row) => row.kind === "work") ? [group(rows, false)] : rows.map(alone));

/** The rest is grouped by kind, so that what happens now can be followed. */
function open(rows: (Work | System)[], running: boolean): ChatItem[] {
  const runs: { kind: string | null; rows: (Work | System)[] }[] = [];
  for (const row of rows) {
    const last = runs.at(-1);
    const kind = row.kind === "work" ? concept(row) : null;
    if (last && (kind === null || last.kind === null || last.kind === kind)) {
      last.rows.push(row);
      last.kind ??= kind;
    } else runs.push({ kind, rows: [row] });
  }
  return runs.flatMap(({ kind, rows }, i) => (kind === null ? rows.map(alone) : [group(rows, running && i === runs.length - 1)]));
}

type Said = Extract<Row, { kind: "conversation" }>;
/** bb lets the user edit the same ones in its own window. All of their text goes back into the field. */
function changes(row: Said, whole: string): Pick<ChatItem, "edit" | "midway" | "marks"> & { text?: string } {
  if (row.role !== "user" || row.initiator !== "user") return {};
  const { kind, status, isGrouped } = row.turnRequest;
  if (kind === "steer") return { midway: true };
  const can = kind === "message" && status === "accepted" && !isGrouped && !row.attachments?.imageUrls.length && whole.length <= MAX_MESSAGE;
  if (!can) return {};
  const marks = marksOf(row.text, row.mentions);
  return { text: whole, edit: row.sourceSeqStart, ...(marks.length ? { marks } : {}) };
}

function message(row: Said): ChatItem[] {
  const letter = letterOf(row);
  if (letter === null) return [];
  if (letter && "step" in letter) return [{ ...blank, id: row.id, role: "work", steps: [letter.step] }];
  const whole = (letter?.text ?? row.text).trim();
  const text = whole.slice(0, MAX_TEXT);
  const before = row.text.length - row.text.trimStart().length;
  const drawn = () => linkPaths(text, letter || row.role !== "user" ? [] : row.mentions?.map((one) => ({ ...one, start: one.start - before, end: one.end - before })));
  const sent = row.attachments;
  const parts: ChatPart[] = [
    ...(sent?.localImagePaths ?? []).map((path) => ({ kind: "image", source: "attachment", path, alt: "" }) as const),
    ...(sent?.imageUrls ?? []).map((path) => ({ kind: "image", source: "web", path, alt: "" }) as const),
    ...(sent?.localFilePaths ?? []).map((path) => {
      const about = sent?.localFileDetails.find((file) => file.path === path);
      return { kind: "file", path, name: about?.name || givenName(path), size: about?.sizeBytes ?? null } as const;
    }),
  ];
  // Only an agent's pictures and pages are taken out of the text around them.
  if (text) parts.push(...(row.role === "user" ? [{ kind: "text", text: drawn() } as const] : splitMessage(text)));
  if (letter) return [{ ...blank, id: row.id, role: "user", text, parts, from: letter.from }];
  if (!parts.length) return [];
  return [{ ...blank, id: row.id, role: row.role, text, parts, ...changes(row, whole) }];
}

/** `end`: whether the last steps are still going on, may be followed by more, or are over for good. */
export function toChatItems(rows: readonly Row[], end: "running" | "idle" | "over" = "idle"): ChatItem[] {
  const items: ChatItem[] = [];
  const last = (rows: (Work | System)[]) => (end === "over" ? closed(rows) : open(rows, end === "running"));
  let run: (Work | System)[] = [];
  const flush = (how: (rows: (Work | System)[]) => ChatItem[]) => {
    items.push(...how(run));
    run = [];
  };
  const visit = (row: Row) => {
    if (row.kind === "conversation") {
      // A message still waiting for its turn does not end the work before it.
      const waiting = row.role === "user" && row.turnRequest.status === "pending";
      flush(waiting ? last : closed);
      items.push(...message(row));
    } else if (row.kind === "turn") {
      flush(closed);
      if (!row.children) return void items.push({ ...blank, id: row.id, role: "work", steps: [foldedTurn(row)], pending: row.status === "pending" });
      row.children.forEach(visit);
      flush(closed);
    } else if (groupable(row)) run.push(row);
    // The island has its own sign for thinking.
    else if (row.kind === "work" || row.status !== "pending" || row.systemKind !== "operation" || row.operationKind !== "reasoning") {
      flush((rows) => open(rows, false));
      if (row.kind === "system" && (row.systemKind === "error" || row.status === "error")) {
        items.push({ ...blank, id: row.id, role: "error", text: oneLine([row.title, row.detail].filter(Boolean).join(": "), 400) });
      } else items.push(alone(row));
    }
  };
  rows.forEach(visit);
  flush(last);
  return items;
}

/** Where the page before this one begins, as bb names it. The island hands it back unread. */
export const pageBefore = z.object({ anchorSeq: z.coerce.number().int().nonnegative(), anchorId: z.string().min(1).max(4000) });
export type PageBefore = z.infer<typeof pageBefore>;

/** What a step shows when it is opened. */
export interface StepDetail {
  command: string;
  /** What a tool was called with. */
  input: string;
  output: string;
  /** The output is a diff. */
  diff: boolean;
  parts: ChatPart[];
  /** What is inside a folded turn. */
  items: ChatItem[];
}

const place = z.object({
  turnId: z.string().min(1).max(300),
  from: z.string().regex(/^\d+$/),
  to: z.string().regex(/^\d+$/),
  item: z.string().min(1).max(600).optional(),
  question: z.string().min(1).max(600).optional(),
});
const MAX_OUTPUT = 20_000;
const cut = (text: string | null | undefined) => {
  const trimmed = (text ?? "").trimEnd();
  return trimmed.length > MAX_OUTPUT ? `${trimmed.slice(0, MAX_OUTPUT)}\n…` : trimmed;
};

/** One line for each thing a tool was told, the way bb writes them. */
const told = (args: Record<string, unknown> | null | undefined) =>
  cut(Object.entries(args ?? {}).map(([name, value]) => `${name}: ${typeof value === "string" ? value : JSON.stringify(value, null, 2)}`).join("\n"));

/** What was asked, what there was to choose from, and what the user said. */
function asked({ questions, answers }: Extract<Work, { workKind: "question" }>) {
  const text = questions.map(({ id, prompt, options = [] }) => {
    const { selected = [], freeText = "" } = answers?.[id] ?? {};
    const lines = options.map(({ value, label, description }) => `- [${selected.includes(value) ? "x" : " "}] ${label}${description ? `: ${description}` : ""}`);
    return [prompt, [...lines, ...(freeText ? [`- [x] ${freeText}`] : [])].join("\n")].join("\n\n");
  });
  return cut(text.join("\n\n"));
}

/** `more` is what the step itself was given in toSteps. */
export async function readStep({ sdk }: Pick<BbPluginApi, "sdk">, threadId: string, more: string): Promise<StepDetail> {
  const { turnId, from, to, item, question } = place.parse(Object.fromEntries(new URLSearchParams(more)));
  const { rows } = await sdk.threads.timelineTurnSummaryDetails({
    threadId,
    turnId,
    sourceSeqStart: from,
    sourceSeqEnd: to,
    ...(item ? { itemId: item } : { deferContent: true }),
  });
  const detail: StepDetail = { command: "", input: "", output: "", diff: false, parts: [], items: [] };
  if (question) {
    const row = rows.find((row) => row.kind === "work" && row.workKind === "question" && row.interactionId === question);
    return row ? { ...detail, parts: [{ kind: "text", text: asked(row as Extract<Work, { workKind: "question" }>) }] } : detail;
  }
  if (!item) return { ...detail, items: toChatItems(rows, "over") };
  for (const row of rows) {
    if (row.kind === "system" && "reasoningId" in row && row.reasoningId === item) return { ...detail, parts: [{ kind: "text", text: cut(row.detail) }] };
    if (row.kind !== "work" || !("callId" in row) || row.callId !== item) continue;
    switch (row.workKind) {
      case "command":
        return { ...detail, command: cut(row.command), output: cut(row.output) };
      case "tool":
        // A plan is there to be read.
        if (row.toolName === "ExitPlanMode" && typeof row.toolArgs?.plan === "string") return { ...detail, output: cut(row.output), parts: [{ kind: "text", text: row.toolArgs.plan }] };
        return { ...detail, input: told(row.toolArgs), output: cut(row.output) };
      case "delegation":
        return { ...detail, input: told(row.toolArgs), parts: row.output.trim() ? [{ kind: "text", text: cut(row.output) }] : [] };
      case "file-change": {
        // The step already names the file.
        const diff = row.change.diff?.replace(/^--- .*\n\+\+\+ .*\n/, "");
        return { ...detail, output: cut(diff ?? row.stderr ?? row.stdout), diff: diff !== undefined };
      }
      case "image-view":
        return { ...detail, parts: [{ kind: "image", source: row.path.startsWith("/") ? "absolute" : "workspace", path: row.path, alt: "", seq: row.sourceSeqStart }] };
    }
  }
  return detail;
}
