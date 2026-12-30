import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { posix } from "node:path";

export type Timeline = Awaited<ReturnType<BbPluginApi["sdk"]["threads"]["timeline"]>>;
/** A row of bb's timeline. */
export type Row = Extract<Timeline, { rows: unknown }>["rows"][number];
export type Work = Extract<Row, { kind: "work" }>;
export type System = Extract<Row, { kind: "system" }>;
type Intent = Extract<Work, { workKind: "command" }>["activityIntents"][number];
type Look = Exclude<Intent, { type: "unknown" }>;

/** One thing the agent did, worded as bb words it. */
export interface Step {
  id: string;
  /** bb's name of the icon. */
  icon: string;
  verb: string;
  subject: string;
  /** How long it took, or how it went wrong. */
  note: string;
  pending: boolean;
  /** Asks /step for what came out of it; null: there is nothing more to see. */
  more: string | null;
}

const plural = (count: number, one: string, many = one + "s") => `${count} ${count === 1 ? one : many}`;
export const oneLine = (text: string, max: number) => {
  const flat = text.replace(/\s+/g, " ").trim();
  return flat.length > max ? flat.slice(0, max - 1) + "…" : flat;
};
export function duration(ms: number) {
  const all = Math.max(0, Math.round(ms / 1000));
  const parts = [[Math.floor(all / 3600), "h"], [Math.floor((all % 3600) / 60), "m"], [all % 60, "s"]] as const;
  return parts.flatMap(([value, unit]) => (value ? [value + unit] : [])).join(" ") || "0s";
}
const fileName = (path: string) => {
  const name = posix.basename(path);
  // Every skill is called the same.
  return name === "SKILL.md" ? posix.join(posix.basename(posix.dirname(path)), name) : name;
};

/** What a row only looked at: files read, folders listed, searches. Empty for anything that did more. */
function looks(row: Row): Look[] {
  if (row.kind !== "work") return [];
  switch (row.workKind) {
    case "command":
      return row.activityIntents.filter((intent) => intent.type !== "unknown");
    case "file-read":
      return [{ type: "read", command: row.path, name: row.path, path: row.path }];
    case "search":
      return row.mode === "content"
        ? [{ type: "search", command: row.query, query: row.query, path: row.path }]
        : [{ type: "list_files", command: row.query, path: row.path ?? (row.query || null) }];
    default:
      return [];
  }
}
const target = (look: Look) =>
  look.type === "read" ? (look.path ?? look.name) : look.type === "search" ? `${look.query}|${look.path}` : look.path;

/** A row with what is left of its looks once repeats are gone. */
interface Act {
  row: Work | System;
  looks: Look[];
}
/** Reading the same file several times in a row counts once. */
function acts(rows: readonly (Work | System)[]): Act[] {
  let last = "";
  return rows.flatMap((row) => {
    const all = looks(row);
    if (!all.length) last = "";
    const fresh = all.filter((look) => {
      const key = `${look.type}:${target(look)}`;
      return key !== last && (last = key);
    });
    return all.length && !fresh.length ? [] : [{ row, looks: fresh }];
  });
}

const changeWords = {
  created: ["Created", "Creating"],
  deleted: ["Deleted", "Deleting"],
  edited: ["Edited", "Editing"],
  renamed: ["Renamed", "Renaming"],
} as const;
function changeOf({ change }: Extract<Work, { workKind: "file-change" }>): keyof typeof changeWords {
  const kind = change.kind?.toLowerCase() ?? "";
  if (change.movePath) return "renamed";
  if (kind.includes("add") || kind.includes("create")) return "created";
  return kind.includes("delete") || kind.includes("remove") ? "deleted" : "edited";
}

/** The kind of work bb counts a row under. */
export function concept(row: Work) {
  if (looks(row).length) return "exploration";
  switch (row.workKind) {
    case "command":
      return "commands";
    case "file-change":
      return "changes";
    case "web-search":
    case "web-fetch":
      return "web";
    case "image-view":
      return "views";
    case "image-generation":
      return "images";
    case "plan-steps":
      return "plan";
    case "extension":
      return "extensions";
    case "delegation":
      return row.toolArgs === undefined ? "subagents" : "tools";
    default:
      return "tools";
  }
}

/** "Ran 5 commands, explored 1 file". `active`: it is still going on. */
export function summary(rows: readonly (Work | System)[], active: boolean) {
  const done = acts(rows).filter((act): act is Act & { row: Work } => act.row.kind === "work");
  const counts = (kind: string) => done.filter(({ row }) => concept(row) === kind);
  const parts = [...new Set(done.map(({ row }) => concept(row)))].map((kind) => {
    const some = counts(kind);
    const verb = (past: string, present: string, what: string) => `${active ? present : past} ${what}`;
    switch (kind) {
      case "exploration": {
        const all = some.flatMap(({ looks }) => looks);
        const of = (type: Look["type"]) => all.filter((look) => look.type === type);
        const words = [...new Set(all.map(({ type }) => type))].map((type) =>
          type === "read"
            ? plural(new Set(of(type).map(target)).size, "file")
            : type === "search"
              ? plural(of(type).length, "search", "searches")
              : plural(of(type).length, "list"),
        );
        return verb("Explored", "Exploring", words.join(", "));
      }
      case "changes": {
        const files = new Map<string, keyof typeof changeWords>();
        for (const { row } of some) if (row.workKind === "file-change") files.set(row.change.movePath ?? row.change.path, changeOf(row));
        const kinds = [...new Set(files.values())];
        const only = kinds.length === 1 ? kinds[0]! : "edited";
        const [past, present] = changeWords[only];
        return verb(past, present, plural(files.size, "file"));
      }
      case "web": {
        const pages = some.filter(({ row }) => row.workKind === "web-fetch").length;
        const queries = some.reduce((sum, { row }) => sum + (row.workKind === "web-search" ? Math.max(1, row.queries.length) : 0), 0);
        const words = [queries && plural(queries, "search query", "search queries"), pages && plural(pages, "web page")];
        return verb("Researched", "Researching", words.filter(Boolean).join(", "));
      }
      case "views":
        return verb("Viewed", "Viewing", plural(some.length, "image"));
      case "images":
        return verb("Generated", "Generating", plural(some.length, "image"));
      case "plan":
        return active ? "Updating plan" : `Updated plan ${plural(some.length, "time")}`;
      case "subagents":
        return verb("Ran", "Running", plural(some.length, "subagent"));
      case "extensions":
        return verb("Ran", "Running", plural(some.length, "plugin step"));
      case "commands":
        return verb("Ran", "Running", plural(some.length, "command"));
      default:
        return verb("Ran", "Running", plural(some.length, "tool"));
    }
  });
  return parts.map((part, i) => (i ? part[0]!.toLowerCase() + part.slice(1) : part)).join(", ");
}

/** "1 error", when something in a group went wrong. */
export function troubles(rows: readonly (Work | System)[]) {
  const count = (status: string) => rows.filter((row) => row.status === status).length;
  const [errors, stopped] = [count("error"), count("interrupted")];
  return [errors && plural(errors, "error"), stopped && `${stopped} interrupted`].filter(Boolean).join(", ");
}

function words(row: Work): [verb: string, subject: string] {
  const active = row.status === "pending";
  const shown = row.workKind === "approval" || row.workKind === "question" ? undefined : row.presentation;
  const say = (past: string, present: string, subject = shown?.title ?? ""): [string, string] => [
    shown ? (active ? shown.label.pending : shown.label.completed) : active ? present : past,
    subject,
  ];
  switch (row.workKind) {
    case "command":
      return row.description ? [row.description, ""] : [active ? "Running" : "Ran", row.command];
    case "tool":
      return say("Ran tool", "Running tool", shown ? shown.title : row.toolName);
    case "file-change":
      return [changeWords[changeOf(row)][active ? 1 : 0], fileName(row.change.movePath ?? row.change.path)];
    case "file-read":
      return say("Read", "Reading", fileName(row.path));
    case "search":
      return say("Searched", "Searching", row.query);
    case "web-search":
      return say("Searched the web", "Searching the web", row.queries.join(", "));
    case "web-fetch":
      return say("Fetched page", "Fetching page", row.url);
    case "image-view":
      return say("Viewed image", "Viewing image", posix.basename(row.path));
    case "image-generation":
      return say("Generated image", "Generating image");
    case "plan-steps":
      return say("Updated plan", "Updating plan", row.steps.find((step) => step.status === "active")?.step ?? row.explanation ?? "");
    case "delegation":
      return say("Ran subagent", "Running subagent", shown?.title ?? row.description ?? row.toolName);
    case "workflow":
      return ["Ran workflow", row.workflowName ?? row.description];
    case "question":
      return [active ? "Waiting for answer" : row.lifecycle === "answered" ? "Answered" : "Asked", row.questions[0]?.prompt ?? ""];
    case "approval":
      return [row.lifecycle === "granted" ? "Permission granted" : active ? "Waiting for permission" : "Permission denied", row.target.toolName ?? ""];
    default:
      return say("Ran plugin step", "Running plugin step");
  }
}

const icons: Partial<Record<Work["workKind"], string>> = {
  "file-change": "EditFile",
  "image-view": "Eye",
  "image-generation": "Palette",
  "web-search": "Globe",
  "web-fetch": "Browser",
  "plan-steps": "ListTodo",
  delegation: "UserRound",
  extension: "Puzzle",
  form: "Puzzle",
  approval: "Lock",
  question: "CircleQuestion",
};
const systemIcons: Record<string, string> = {
  reasoning: "AiBrain01",
  compaction: "CircleArrowShrink",
  "context-clear": "Clean",
  "thread-provisioning": "Terminal",
};

/** Where to find the full row again. */
const locate = (row: Row, part: { item?: string; question?: string } = {}) =>
  row.turnId
    ? new URLSearchParams({ turnId: row.turnId, from: `${row.sourceSeqStart}`, to: `${row.sourceSeqEnd}`, ...part }).toString()
    : null;

function took(row: { startedAt: number; completedAt?: number | null }) {
  const ms = (row.completedAt ?? row.startedAt) - row.startedAt;
  return ms > 1000 ? duration(ms) : "";
}

/** The lines shown for these rows, one per thing done. */
export function toSteps(rows: readonly (Work | System)[]): Step[] {
  return acts(rows).flatMap(({ row, looks }): Step[] => {
    const wrong = row.status === "error" || row.status === "interrupted" ? row.status : "";
    const pending = row.status === "pending";
    const step = (verb: string, subject: string, rest: Partial<Step>): Step => ({
      id: row.id,
      icon: "",
      verb: oneLine(verb, 200),
      subject: oneLine(subject, 200),
      note: [took("completedAt" in row ? row : { startedAt: 0 }), wrong].filter(Boolean).join(" "),
      pending,
      more: null,
      ...rest,
    });
    if (row.kind === "system") {
      const kind = row.systemKind === "operation" ? row.operationKind : row.systemKind;
      const item = "reasoningId" in row ? (row.reasoningId ?? undefined) : undefined;
      return [step(kind === "reasoning" ? "Thought" : row.title, "", { icon: systemIcons[kind] ?? "AlertCircle", more: item ? locate(row, { item }) : null })];
    }
    if (looks.length && row.workKind === "command") {
      return looks.map((look, i) => {
        const [past, present] = { read: ["Read", "Reading"], search: ["Searched", "Searching"], list_files: ["Listed", "Listing"] }[look.type];
        const place = look.path ? ` in ${look.path}` : "";
        const subject =
          look.type === "read" ? fileName(look.path ?? look.name) : look.type === "search" ? (look.query ? `for ${look.query}` : "files") + place : `files${place}`;
        return step(pending ? present! : past!, subject, {
          id: `${row.id}:${i}`,
          icon: { read: "FileText", search: "Search", list_files: "Folder" }[look.type],
          note: wrong,
        });
      });
    }
    const [verb, subject] = words(row);
    const approval = "approvalStatus" in row ? row.approvalStatus : null;
    const opens = ["command", "tool", "file-change", "image-view", "delegation"].includes(row.workKind) && "callId" in row;
    const { added = 0, removed = 0 } = row.workKind === "file-change" ? row.change.diffStats : {};
    const shown = row.workKind === "approval" || row.workKind === "question" ? undefined : row.presentation;
    return [
      step(approval === "denied" ? "Permission denied:" : approval ? "Waiting for approval:" : verb, subject, {
        icon: shown?.icon.glyph ?? icons[row.workKind] ?? "Terminal",
        more: opens ? locate(row, { item: row.callId }) : row.workKind === "question" ? locate(row, { question: row.interactionId }) : null,
        ...(added || removed ? { note: [added && `+${added}`, removed && `−${removed}`, wrong].filter(Boolean).join(" ") } : {}),
      }),
    ];
  });
}

/** A finished turn that bb keeps folded: "Worked for 3m 7s". */
export function foldedTurn(row: Extract<Row, { kind: "turn" }>): Step {
  const pending = row.status === "pending";
  return {
    id: row.id,
    icon: "",
    verb: pending ? "Working" : row.completedAt ? "Worked for" : "Worked",
    subject: "",
    note: row.completedAt ? duration(row.completedAt - row.startedAt) : "",
    pending,
    more: locate(row),
  };
}
