import { type BbPluginApi, experimental_BbHttpError as BbHttpError } from "@get-bb/plugin-sdk";
import { z } from "zod";
import { attachment, givenName } from "./attachments.ts";
import { MAX_MESSAGE } from "./chat.ts";
import { rewritten } from "./edit.ts";
import { type Mark, mark, marksOf, type NameOf, plainMentions, type Tag } from "./mentions.ts";
import type { ChatPart } from "./parts.ts";
import { oneLine } from "./steps.ts";

type Sdk = Pick<BbPluginApi["sdk"], "threads" | "system">;
type Row = Awaited<ReturnType<BbPluginApi["sdk"]["threads"]["queuedMessages"]["list"]>>[number];
type Notice = NonNullable<Row["systemNotice"]>;
export type Display = Awaited<ReturnType<BbPluginApi["sdk"]["threads"]["get"]>>["runtime"]["displayStatus"];

/** Words with a moment in them. The window writes the moment, in the time and the manner of its own Mac. */
interface Timed {
  text: string;
  at: number | null;
  after: string;
}
/** A message bb keeps until the agent can take it, as the window shows it above the field. The rules are those of bb's own window. */
export interface Queued {
  id: string;
  title: Timed;
  /** The words as they were written, for the field. Null: they cannot be changed. */
  text: string | null;
  /** What was picked for it from a list. */
  marks: Mark[];
  /** The files that go with it. */
  files: ChatPart[];
  /** The thread that has written it. Null: the user has. */
  from: string | null;
  /** Why it is still here, if it is not just its turn. `counts`: and how long that will be. */
  waits: (Timed & { counts: boolean }) | null;
  failed: boolean;
  /** It can go at once, or as soon as the agent is up. Null: not now. */
  sends: "now" | "ready" | null;
  moves: boolean;
  /** It goes together with the next one. */
  joined: boolean;
  /** It is on its way. */
  going: boolean;
  updatedAt: number;
}

export interface Around {
  nameOf: NameOf;
  /** What a plugin that holds messages back is called. */
  pluginName: (id: string) => string;
  /** What the thread does, and whether it waits for an answer of the user. */
  display: Display;
  asking: boolean;
}

/** bb shows no news that go to the agent by themselves in a moment. */
const passing = ({ systemNotice, failureReason, waitingOn }: Row) => systemNotice !== null && failureReason === null && (waitingOn === null || waitingOn.kind === "time");
export const visible = (rows: readonly Row[]) => rows.filter((row) => !passing(row));

const wordsOf = (row: Row) => {
  const shown = row.content.filter((part) => part.visibility !== "agent-only");
  return { shown, text: shown.flatMap((part) => (part.type === "text" && part.text.trim() ? [part.text] : [])).join("\n\n") };
};
/** Whatever has to be named before the queue can be shown. */
export const namedIn = (rows: readonly Row[]) => ({
  text: rows.map((row) => wordsOf(row).text).join("\n"),
  threads: rows.flatMap(({ initiator, senderThreadId }) => (initiator === "agent" && senderThreadId ? [senderThreadId] : [])),
  plugins: rows.flatMap(({ waitingOn }) => (waitingOn?.kind === "plugin" ? [waitingOn.pluginId] : [])),
});

const NEWS = {
  "ownership-assigned": "assigned to the agent",
  "ownership-removed": "unassigned",
  "child-needs-attention": "needs attention",
  "child-completed": "finished",
  "child-failed": "failed",
  "child-interrupted": "was interrupted",
} as Partial<Record<Notice["kind"], string>>;
function newsOf({ kind, subject }: Notice) {
  switch (subject?.kind) {
    case "thread":
      return `${subject.threadName} ${NEWS[kind] ?? "has news"}`;
    case "thread-batch":
      return kind === "ownership-batch" ? `Ownership changed for ${subject.count} threads` : `${subject.count} threads updated`;
    case "tool-call":
      return `Result of ${subject.toolName}`;
    case "directory":
      return `Continue in ${subject.path}`;
    default:
      return "A note from bb";
  }
}

const RESTARTED = "bb restarted";
const said = (text: string, at: number | null = null, after = ""): Timed => ({ text, at, after });

function titleOf(row: Row, text: string, files: ChatPart[], nameOf: NameOf): Timed {
  if (row.systemNotice) return said(newsOf(row.systemNotice));
  if (row.payload.kind === "retry") return row.payload.reason === RESTARTED ? said("Resume after bb restarted") : said("Retry of the failed turn from", row.createdAt);
  const line = oneLine(plainMentions(text, nameOf), 400);
  if (line) return said(line);
  const [first] = files;
  return said(files.length > 1 ? `${files.length} files` : first && "path" in first ? (first.kind === "file" ? first.name : givenName(first.path)) : "Empty message");
}

function waitOf(row: Row, { pluginName, display }: Around): Queued["waits"] {
  const wait = (text: string, at: number | null = null, after = "", counts = false) => ({ ...said(text.slice(0, 1).toUpperCase() + text.slice(1), at, after), counts });
  const { waitingOn, payload, sendAt } = row;
  // On its way: that is over at once.
  if (row.state === "claimed") return null;
  if (row.failureReason !== null) return wait(row.failureReason);
  if (waitingOn?.kind === "superseded") return wait("Not sent · a newer message was sent after it");
  const held = waitingOn?.kind === "plugin" ? `held by ${pluginName(waitingOn.pluginId)} · ${waitingOn.reason}` : "";
  if (payload.kind === "retry") {
    const resumes = payload.reason === RESTARTED, attempt = `attempt ${payload.attempt}`;
    const before = [resumes ? "" : payload.reason, held];
    return sendAt === null
      ? wait([...before, attempt].filter(Boolean).join(" · "))
      : wait([...before, resumes ? "resuming at" : "retrying at"].filter(Boolean).join(" · "), sendAt, `· ${attempt}`);
  }
  switch (waitingOn?.kind) {
    case "time":
      return sendAt === null ? wait("Scheduled") : wait("Scheduled for", sendAt, "", true);
    case "turn-starting":
      return wait(display === "error" ? "The turn did not start · goes with the next one" : "Waiting for the turn to start");
    case "stopping":
      return wait("Goes when the agent has stopped");
    case "provisioning":
      return wait("Waiting for the environment");
    case "host-offline":
      return wait(`Waiting for ${waitingOn.hostName}`);
    case "interaction":
      return wait("Waiting for your reply");
    case "app-update":
      return wait("Goes after bb has restarted to update");
    case "plugin":
      return wait(held);
    default:
      // It is only not its turn yet.
      return null;
  }
}

function sendsOf(row: Row, { display, asking }: Around): Queued["sends"] {
  if (row.state === "claimed" || asking || display === "waiting-for-host") return null;
  if (display === "provisioning" || display === "starting") return "ready";
  const free = row.failureReason !== null || row.waitingOn === null || ["time", "plugin", "thread-busy", "superseded"].includes(row.waitingOn.kind);
  return free ? "now" : null;
}

export function toQueue(rows: readonly Row[], around: Around): Queued[] {
  return visible(rows).map((row, i, all) => {
    const { shown, text } = wordsOf(row);
    const files = shown.flatMap((part): ChatPart[] => {
      if (part.type === "localImage") return [{ kind: "image", source: "attachment", path: part.path, alt: "" }];
      return part.type === "localFile" ? [{ kind: "file", path: part.path, name: part.name || givenName(part.path), size: part.sizeBytes ?? null }] : [];
    });
    const going = row.state === "claimed";
    // The field knows words and files of bb, and would lose a picture from the web.
    const whole = shown.every(({ type }) => type === "text" || type === "localImage" || type === "localFile") && text.length <= MAX_MESSAGE;
    return {
      id: row.id,
      title: titleOf(row, text, files, around.nameOf),
      text: row.editable && !going && whole ? text : null,
      marks: shown.flatMap((part) => (part.type === "text" ? marksOf(part.text, part.mentions) : [])),
      files,
      from: row.initiator === "agent" && row.senderThreadId && row.payload.kind !== "retry" ? around.nameOf("thread", row.senderThreadId) ?? "another thread" : null,
      waits: waitOf(row, around),
      failed: row.failureReason !== null,
      sends: sendsOf(row, around),
      moves: !going && row.systemNotice === null,
      joined: row.groupWithNext && i < all.length - 1,
      going,
      updatedAt: row.updatedAt,
    };
  });
}

// MARK: What the user does

/**
 * How a message goes to an agent: Enter follows the setting of bb, ⌘Enter does the other thing. An agent that is about to
 * stop takes nothing, and one that has nothing to do starts on whatever comes.
 */
export const modeOf = (display: Display | undefined, steers: boolean, other: boolean) =>
  steers !== other && ["active", "provisioning", "starting", "waiting-for-host"].includes(display ?? "") ? ("steer-if-active" as const) : ("queue-if-active" as const);

const id = z.string().min(1).max(200);
const one = { threadId: id, messageId: id };
export const queueAction = z.discriminatedUnion("do", [
  /** `steer`: into the turn that goes on or is about to. */
  z.strictObject({ do: z.literal("send"), ...one, steer: z.boolean() }),
  z.strictObject({ do: z.literal("delete"), ...one }),
  /** Between these two of the ones on screen. */
  z.strictObject({ do: z.literal("move"), ...one, previous: id.nullable(), next: id.nullable() }),
  /** It stays while the user changes it, for as long as the answer says. */
  z.strictObject({ do: z.literal("hold"), ...one }),
  z.strictObject({ do: z.literal("release"), ...one }),
  z
    .strictObject({ do: z.literal("change"), ...one, updatedAt: z.number(), text: z.string().trim().max(MAX_MESSAGE), attachments: z.array(attachment).max(100).default([]), marks: z.array(mark).max(200).optional() })
    .refine(({ text, attachments }) => text !== "" || attachments.length > 0),
]);
export type QueueAction = z.infer<typeof queueAction>;

/** `gone`: the message is no longer there, or no longer to be changed. That is nobody's fault. */
export async function onQueue(sdk: Sdk, action: QueueAction, tags: (text: string) => Tag[]): Promise<{ ok: true } | { leaseMs: number } | { gone: true }> {
  const { queuedMessages: queue } = sdk.threads;
  const message = { threadId: action.threadId, queuedMessageId: action.messageId };
  const unless = (statuses: number[]) => (error: unknown) => {
    if (error instanceof BbHttpError && statuses.includes(error.status)) return { gone: true } as const;
    throw error;
  };
  switch (action.do) {
    case "send":
      await queue.send({ ...message, mode: action.steer ? "steer" : "auto" });
      return { ok: true };
    case "delete":
      return await queue.delete(message).then(() => ({ ok: true }) as const, unless([404]));
    case "move":
      await queue.reorder({ ...message, previousQueuedMessageId: action.previous, nextQueuedMessageId: action.next });
      return { ok: true };
    case "hold":
      return await queue.experimental_holdForEdit(message).then(({ leaseMs }) => ({ leaseMs }), unless([404, 409]));
    case "release":
      return await queue.experimental_releaseEditHold(message).then(() => ({ ok: true }) as const, unless([404]));
    case "change": {
      const row = (await queue.list({ threadId: action.threadId })).find(({ id }) => id === action.messageId);
      if (!row) return { gone: true };
      const input = rewritten(wordsOf(row).shown, action, tags(action.text));
      return await queue.update({ ...message, expectedUpdatedAt: action.updatedAt, input }).then(() => ({ ok: true }) as const, unless([404]));
    }
  }
}
