import assert from "node:assert/strict";
import { test } from "node:test";
import { registerHttp } from "../lib/http.ts";

test("the window turns Psst off on the Mac it is on", async () => {
  const routes = new Map(), off = [];
  registerHttp({ http: { route: (_method, path, run) => routes.set(path, run) }, log: { warn() {} } }, { seen() {}, turnOff: async (mac) => void off.push(mac) });
  const ask = async (headers) => {
    const all = { "x-bb-plugin-token": "t", ...headers };
    return routes.get("/off")({ req: { url: "http://127.0.0.1/off", header: (name) => all[name], json: async () => ({}) }, json: (value, status = 200) => ({ value, status }) });
  };
  assert.equal((await ask({})).status, 200);
  assert.equal((await ask({ "x-psst-mac": "host_mini", "x-psst-pages": "http://127.0.0.1:1" })).status, 200);
  assert.deepEqual(off, [null, "host_mini"]);
});
