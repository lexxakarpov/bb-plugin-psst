import assert from "node:assert/strict";
import { test } from "node:test";
import { registerHttp } from "../lib/http.ts";

test("a thread is archived with those below it, and all of them come back, the last first", async () => {
  const routes = new Map(), back = [];
  const threads = { archive: async ({ threadId }) => ({ ok: true, archivedThreadIds: [threadId, "child"] }), unarchive: async ({ threadId }) => back.push(threadId) };
  registerHttp({ http: { route: (_method, path, run) => routes.set(path, run) }, sdk: { threads }, log: { warn() {} } }, { state: { schedule() {} }, seen() {} });
  const post = async (path, body) => {
    const headers = { "x-bb-plugin-token": "t" };
    return routes.get(path)({ req: { url: "http://127.0.0.1/" + path, header: (name) => headers[name], json: async () => body }, json: (value, status = 200) => ({ value, status }) });
  };
  const { value } = await post("/archive", { threadId: "thr" });
  assert.deepEqual(value, { threadIds: ["thr", "child"] });
  assert.equal((await post("/unarchive", value)).status, 200);
  assert.deepEqual(back, ["child", "thr"]);
  assert.equal((await post("/unarchive", { threadIds: [] })).status, 400);
});
