import assert from "node:assert/strict";
import { test } from "node:test";
import { registerHttp } from "../lib/http.ts";

const serve = (threads) => {
  const routes = new Map();
  registerHttp({ http: { route: (_method, path, run) => routes.set(path, run) }, sdk: { threads }, log: { warn() {} } }, { state: { threads: [], schedule() {} }, seen() {} });
  return async (path, body) => {
    const headers = { "x-bb-plugin-token": "t" };
    return routes.get(path)({ req: { url: "http://127.0.0.1/" + path, header: (name) => headers[name], json: async () => body }, json: (value, status = 200) => ({ value, status }) });
  };
};

test("a thread is archived with those below it, and all of them come back, the last first", async () => {
  const back = [];
  const threads = { archive: async ({ threadId }) => ({ ok: true, archivedThreadIds: [threadId, "child"] }), unarchive: async ({ threadId }) => back.push(threadId) };
  const post = serve(threads);
  const { value } = await post("/archive", { threadId: "thr" });
  assert.deepEqual(value, { threadIds: ["thr", "child"] });
  assert.equal((await post("/unarchive", value)).status, 200);
  assert.deepEqual(back, ["child", "thr"]);
  assert.equal((await post("/unarchive", { threadIds: [] })).status, 400);
});

test("what the menu of a thread does, bb does", async () => {
  const done = [];
  const post = serve({
    pin: async ({ threadId }) => done.push("pin " + threadId),
    unpin: async ({ threadId }) => done.push("unpin " + threadId),
    experimental_regenerateTitle: async ({ threadId }) => ({ title: "Maps for " + threadId }),
    experimental_listCascade: async ({ threadIds: [threadId], action }) => ({ threads: [{ threadId, cascadeThreadIds: action === "delete" ? [threadId, "b", "c"] : [] }] }),
    delete: async (asked) => done.push(asked),
  });
  await post("/pin", { threadId: "a", pinned: true });
  await post("/pin", { threadId: "a", pinned: false });
  assert.deepEqual((await post("/title", { threadId: "a" })).value, { title: "Maps for a" });
  assert.deepEqual((await post("/cascade", { threadId: "a" })).value, { count: 2 });
  await post("/delete", { threadId: "a" });
  assert.deepEqual(done, ["pin a", "unpin a", { threadId: "a", childThreadsConfirmed: true }]);
});
