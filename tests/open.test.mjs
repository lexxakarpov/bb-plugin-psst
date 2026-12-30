import assert from "node:assert/strict";
import { test } from "node:test";
import { openInBB } from "../lib/open.ts";

const bb = (effectiveUrl, delivered = 1, opened = []) => ({
  opened,
  server: { loopbackBaseUrl: "http://127.0.0.1:38886" },
  sdk: {
    threads: { open: async (asked) => (opened.push(asked), { delivered }) },
    system: { config: async () => ({ serverAccess: { effectiveUrl } }) },
  },
});

test("a thread opens in the windows of bb, and has an address for a browser", async () => {
  const here = bb(null, 0);
  assert.deepEqual(await openInBB(here, { threadId: "thr_1", path: "/a/b.md" }), { delivered: 0, url: "http://127.0.0.1:38886/threads/thr_1" });
  assert.deepEqual(here.opened, [{ threadId: "thr_1", file: { source: "host", path: "/a/b.md", lineNumber: null } }]);
  assert.deepEqual(await openInBB(here, {}), { delivered: 0, url: "http://127.0.0.1:38886/" });
  assert.equal(here.opened.length, 1);
});

test("on another Mac the address is the one bb has for others", async () => {
  assert.equal((await openInBB(bb("https://bb.example"), { threadId: "thr_1" }, true)).url, "https://bb.example/threads/thr_1");
  assert.equal((await openInBB(bb(null), { threadId: "thr_1" }, true)).url, null);
});
