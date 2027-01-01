import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { randomUUID } from "node:crypto";
import type { Attachment } from "./attachments.ts";
import type { Tag } from "./mentions.ts";
import type { Mode } from "./mode.ts";

type Threads = BbPluginApi["sdk"]["threads"];
type Input = Parameters<Threads["editMessage"]>[0]["input"];
type Mention = NonNullable<Extract<Input[number], { type: "text" }>["mentions"]>[number];

export interface Edit {
  threadId: string;
  /** The message, as `ChatItem.edit` names it. */
  seq: number;
  text: string;
  attachments: Attachment[];
  permissionMode?: Mode;
  /** How fast, as bb names it. */
  serviceTier?: string;
}

/** The commands, files and whatever else bb had marked in the message, as far as the new text still has them. */
function kept(sent: Input, text: string, tags: Tag[]): Mention[] {
  const all: Mention[] = [...tags];
  for (const part of sent) {
    if (part.type !== "text") continue;
    for (const { start, end, resource } of part.mentions ?? []) {
      const word = part.text.slice(start, end).replace(/[\\^$.*+?()[\]{}|/-]/g, "\\$&");
      if (!word) continue;
      for (const { index, 0: found } of text.matchAll(new RegExp(`(?<![\\p{L}\\d_])${word}(?![\\p{L}\\d_])`, "gu"))) {
        const place = { start: index, end: index + found.length };
        if (all.some((other) => other.start < place.end && place.start < other.end)) continue;
        all.push({ ...place, resource });
        break;
      }
    }
  }
  return all.sort((one, other) => one.start - other.start);
}

/** Other words and files in place of the ones that were sent. What is still the same stays as bb had it. */
export function rewritten(sent: Input, { text, attachments }: Pick<Edit, "text" | "attachments">, tags: Tag[]): Input {
  const file = (path: string) => sent.find((part) => "path" in part && part.path === path);
  return [...(text ? [{ type: "text" as const, text, mentions: kept(sent, text, tags) }] : []), ...attachments.map((one) => file(one.path) ?? one)];
}

/**
 * Puts other words in place of a message. bb stops the agent, forgets the message and all that came after it, takes the
 * agent back to where it was before, and has it start from there. What it has done to files stays.
 */
export async function editMessage({ sdk }: Pick<BbPluginApi, "sdk">, { threadId, seq, text, attachments, permissionMode, serviceTier }: Edit, tags: Tag[]) {
  const [event] = await sdk.threads.events.list({ threadId, types: ["client/turn/requested"], afterSeq: seq - 1, limit: 1 }).catch(() => []);
  const sent: Input = event?.seq === seq && event.type === "client/turn/requested" ? event.data.input : [];
  await sdk.threads.editMessage({
    threadId,
    operationId: randomUUID(),
    // If the message is no longer there, nothing happens.
    expectedRequestSequence: seq,
    input: rewritten(sent, { text, attachments }, tags),
    ...(permissionMode ? { permissionMode } : {}),
    ...(serviceTier ? { serviceTier } : {}),
  });
}
