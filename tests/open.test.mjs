import assert from "node:assert/strict";
import { test } from "node:test";
import { going, linkTo, openInBB } from "../lib/open.ts";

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

test("an automation opens on its page, and several on the one with all of them", async () => {
  const published = [], here = { ...bb(null), realtime: { publish: (_channel, told) => published.push(going.parse(told).href) } };
  assert.deepEqual(await openInBB(here, { automation: { id: "auto_1", projectId: "proj_1" } }), { delivered: 1, url: "http://127.0.0.1:38886/plugins/automations/automations/proj_1/auto_1" });
  await openInBB(here, { automation: null });
  assert.deepEqual(published, ["/plugins/automations/automations/proj_1/auto_1", "/plugins/automations/automations"]);
  assert.equal(here.opened.length, 0);
});

test("the link of a thread works everywhere, if bb has an address for that", async () => {
  assert.equal(await linkTo(bb("https://bb.example"), "thr_1"), "https://bb.example/threads/thr_1");
  assert.equal(await linkTo(bb(null), "thr_1"), "http://127.0.0.1:38886/threads/thr_1");
  await assert.rejects(linkTo(bb(null), "thr_1", true), /no address/);
});
