import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { createReadStream } from "node:fs";
import { access, readdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { z } from "zod";

// The parts of Claude Code's session log that matter here.
const entry = z.object({ timestamp: z.string(), message: z.object({ content: z.array(z.unknown()) }) });
const look = z.object({ type: z.literal("tool_use"), id: z.string(), input: z.object({ file_path: z.string() }) });
const picture = z.object({ type: z.literal("image"), source: z.object({ type: z.literal("base64"), data: z.string(), media_type: z.string() }) });
const sight = z.object({ type: z.literal("tool_result"), tool_use_id: z.string(), content: z.array(z.unknown()) });

const place = z.object({ providerThreadId: z.string().regex(/^[\w-]+$/) });

async function sessionLog(session: string) {
  const projects = join(process.env.CLAUDE_CONFIG_DIR || join(homedir(), ".claude"), "projects");
  const files = (await readdir(projects).catch(() => [])).map((folder) => join(projects, folder, session + ".jsonl"));
  return Promise.any(files.map((file) => access(file).then(() => file))).catch(() => null);
}

/** On another machine. */
export type SeenElsewhere = (hostId: string, session: string, path: string, at: number) => Promise<{ bytes: Buffer; mimeType: string } | null>;

/**
 * A picture as the agent saw it. bb keeps only the path of the file, and agents delete or redraw such files, but
 * Claude Code keeps the picture itself in the log of its session, on the machine it runs on. Null when there is no such
 * log or picture.
 */
export async function seenImage({ sdk }: Pick<BbPluginApi, "sdk">, threadId: string, path: string, seq: number, elsewhere?: SeenElsewhere) {
  const [event] = await sdk.threads.events.list({ threadId, afterSeq: seq - 1, limit: 1 });
  const found = place.safeParse(event?.data);
  if (!event || !found.success) return null;
  const session = found.data.providerThreadId;
  if (elsewhere) {
    const [thread, { primaryHostId }] = await Promise.all([sdk.threads.get({ threadId, include: "environment" }), sdk.system.config()]);
    const hostId = "environment" in thread ? thread.environment?.hostId : null;
    if (hostId && hostId !== primaryHostId) return elsewhere(hostId, session, path, event.createdAt);
  }
  const picture = await pictureInLog(session, path, event.createdAt);
  return picture && { bytes: Buffer.from(picture.data, "base64"), mimeType: picture.mimeType };
}

/** The picture at `path` that an agent has looked at around the time `at`, in base64. */
export async function pictureInLog(session: string, path: string, at: number) {
  const file = /^[\w-]+$/.test(session) ? await sessionLog(session) : null;
  if (!file) return null;
  const name = JSON.stringify(path);
  const looks = new Set<string>();
  let best: { away: number; data: string; mimeType: string } | null = null;
  for await (const line of createInterface({ input: createReadStream(file), crlfDelay: Infinity })) {
    // A log takes tens of megabytes, almost all of it other things.
    if (!line.includes(name) && ![...looks].some((id) => line.includes(id))) continue;
    const { success, data } = entry.safeParse(JSON.parse(line));
    if (!success) continue;
    for (const block of data.message.content) {
      const looked = look.safeParse(block);
      if (looked.success && looked.data.input.file_path === path) looks.add(looked.data.id);
      const saw = sight.safeParse(block);
      if (!saw.success || !looks.delete(saw.data.tool_use_id)) continue;
      const found = saw.data.content.map((part) => picture.safeParse(part)).find((part) => part.success)?.data;
      // The same file may have been looked at again after a change.
      const away = Math.abs(Date.parse(data.timestamp) - at);
      if (found && (!best || away < best.away)) best = { away, data: found.source.data, mimeType: found.source.media_type };
    }
  }
  return best;
}
