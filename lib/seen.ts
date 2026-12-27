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

/**
 * A picture as the agent saw it. bb keeps only the path of the file, and agents delete or redraw such files, but
 * Claude Code keeps the picture itself in the log of its session. Null when there is no such log or picture.
 */
export async function seenImage({ sdk }: Pick<BbPluginApi, "sdk">, threadId: string, path: string, seq: number) {
  const [event] = await sdk.threads.events.list({ threadId, afterSeq: seq - 1, limit: 1 });
  const session = place.safeParse(event?.data);
  const file = session.success ? await sessionLog(session.data.providerThreadId) : null;
  if (!event || !file) return null;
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
      const away = Math.abs(Date.parse(data.timestamp) - event.createdAt);
      if (found && (!best || away < best.away)) best = { away, data: found.source.data, mimeType: found.source.media_type };
    }
  }
  return best && { bytes: Buffer.from(best.data, "base64"), mimeType: best.mimeType };
}
