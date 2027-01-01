import { type BbPluginApi, experimental_BbHttpError as BbHttpError } from "@get-bb/plugin-sdk";
import { type Around as Rules, type Queued as Line, shownOf, toQueue as linesOf, visible, type Waiting } from "bb-plugin-quiet-input/core";
import { z } from "zod";
import { attachment } from "./attachments.ts";
import { MAX_MESSAGE } from "./chat.ts";
import { rewritten } from "./edit.ts";
import { type Mark, mark, marksOf, type NameOf, plainMentions, type Tag } from "./mentions.ts";
import type { ChatPart } from "./parts.ts";

type Sdk = Pick<BbPluginApi["sdk"], "threads" | "system">;

/** A message bb keeps until the agent can take it, as the window shows it above the field. */
export interface Queued extends Omit<Line, "files"> {
  /** What was picked for it from a list. */
  marks: Mark[];
  files: ChatPart[];
}
export interface Around extends Omit<Rules, "plain" | "threadName" | "most"> {
  nameOf: NameOf;
}

/** The rules, and all but the marks, come from Quiet Input. */
export function toQueue(rows: readonly Waiting[], { nameOf, ...around }: Around): Queued[] {
  const lines = linesOf(rows, { ...around, plain: ({ text }) => plainMentions(text, nameOf), threadName: (id) => nameOf("thread", id), most: MAX_MESSAGE });
  return visible(rows).map((row, at) => ({
    ...lines[at]!,
    marks: shownOf(row).flatMap((part) => (part.type === "text" ? marksOf(part.text, part.mentions) : [])),
    files: lines[at]!.files.map((file) => (file.kind === "image" ? { ...file, source: "attachment" as const, alt: "" } : file)),
  }));
}

// MARK: What the user does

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
      const input = rewritten(shownOf(row), action, tags(action.text));
      return await queue.update({ ...message, expectedUpdatedAt: action.updatedAt, input }).then(() => ({ ok: true }) as const, unless([404]));
    }
  }
}
