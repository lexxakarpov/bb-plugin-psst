import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { readImage } from "../lib/media.ts";

const looked = (id, path) => ({ timestamp: "2026-12-25T10:00:00.000Z", message: { content: [{ type: "tool_use", id, name: "Read", input: { file_path: path } }] } });
const saw = (id, timestamp, text) => ({
  timestamp,
  message: { content: [{ type: "tool_result", tool_use_id: id, content: [{ type: "image", source: { type: "base64", data: Buffer.from(text).toString("base64"), media_type: "image/png" } }] }] },
});

test("a picture is shown as the agent saw it, also when its file is gone", async () => {
  const home = mkdtempSync(join(tmpdir(), "psst-seen-"));
  const before = process.env.CLAUDE_CONFIG_DIR;
  process.env.CLAUDE_CONFIG_DIR = home;
  try {
    mkdirSync(join(home, "projects/-x"), { recursive: true });
    mkdirSync(join(home, "projects/-empty"));
    const lines = [
      { type: "summary", note: "/t/a.png" },
      looked("1", "/t/a.png"),
      saw("1", "2026-12-25T10:00:01.000Z", "first"),
      looked("2", "/t/b.png"),
      saw("2", "2026-12-25T10:00:02.000Z", "other"),
      looked("3", "/t/a.png"),
      saw("3", "2026-12-25T10:05:00.000Z", "redrawn"),
    ];
    writeFileSync(join(home, "projects/-x/session-1.jsonl"), lines.map((line) => JSON.stringify(line)).join("\n"));
    const at = { 7: "2026-12-25T10:00:01.010Z", 9: "2026-12-25T10:04:59.900Z" };
    const bb = (providerThreadId) => ({
      sdk: {
        threads: {
          events: { list: async ({ afterSeq }) => [{ createdAt: Date.parse(at[afterSeq + 1]), data: { providerThreadId } }] },
          get: async () => ({ environment: { id: "env", path: "/w", hostId: "h" } }),
        },
        files: { read: async () => { throw Object.assign(new Error("HTTP 404: Path does not exist"), { status: 404 }); } },
      },
    });
    // The log is where the agent runs.
    const elsewhere = bb("session-1"), asked = [];
    elsewhere.sdk.system = { config: async () => ({ primaryHostId: "server" }) };
    const far = await readImage(elsewhere, { threadId: "thr", source: "absolute", path: "/t/a.png", seq: 7 }, async (...picture) => (asked.push(picture), { bytes: Buffer.from("far"), mimeType: "image/png" }));
    assert.deepEqual([far.bytes.toString(), asked], ["far", [["h", "session-1", "/t/a.png", Date.parse(at[7])]]]);

    const read = async (session, path, seq) => (await readImage(bb(session), { threadId: "thr", source: "absolute", path, seq })).bytes.toString();
    assert.equal(await read("session-1", "/t/a.png", 7), "first");
    assert.equal(await read("session-1", "/t/a.png", 9), "redrawn");
    for (const [session, path] of [["session-1", "/t/never.png"], ["session-2", "/t/a.png"], ["../-x/session-1", "/t/a.png"]]) {
      await assert.rejects(read(session, path, 7), /the file is gone/);
    }
  } finally {
    if (before === undefined) delete process.env.CLAUDE_CONFIG_DIR;
    else process.env.CLAUDE_CONFIG_DIR = before;
    rmSync(home, { recursive: true });
  }
});
