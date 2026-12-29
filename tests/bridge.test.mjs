import assert from "node:assert/strict";
import { test } from "node:test";
import { Bridge } from "../lib/bridge.ts";
import { cut, PART, Pieces } from "../lib/far-contract.ts";
import { pageAddress } from "../lib/macs.ts";

/** A door on this Mac, and what was asked through it. */
async function door(t) {
  const asked = [], dropped = [];
  const bridge = new Bridge((ask) => asked.push(ask), (id) => dropped.push(id));
  await bridge.open();
  t.after(() => bridge.close());
  const get = (path, { token = bridge.token, ...more } = {}) => fetch(bridge.endpoint + path, { headers: { "x-bb-plugin-token": token }, ...more });
  const next = async (count = 1) => {
    while (asked.length < count) await new Promise((done) => setTimeout(done, 2));
    return asked.at(-1);
  };
  return { bridge, asked, dropped, get, next };
}
const text = (words) => Buffer.from(words).toString("base64");

test("what is too long for one message goes in pieces, in whatever order they come", () => {
  const bytes = Buffer.alloc(PART * 2 + 5, 7);
  bytes[PART] = 9;
  const parts = cut(bytes).map((body, at, { length: of }) => ({ body, at, of }));
  assert.equal(parts.length, 3);
  const pieces = new Pieces();
  assert.equal(pieces.add(parts[2]), null);
  assert.equal(pieces.add(parts[0]), null);
  assert.equal(pieces.add(parts[0]), null);
  assert.ok(pieces.add(parts[1]).equals(bytes));
  assert.equal(new Pieces().add({ at: 0, of: 1, body: cut(Buffer.alloc(0))[0] }).length, 0);
});

test("a request is handed on, and gets the answer", async (t) => {
  const { bridge, get, next } = await door(t);
  bridge.here(5);
  const response = get("/file?threadId=t&link=a%2Bb", { method: "POST", body: "grüße" });
  const { id, method, url, page, body } = await next();
  assert.deepEqual([method, url, page, Buffer.from(body, "base64").toString()], ["POST", "/file?threadId=t&link=a%2Bb", false, "grüße"]);
  bridge.answer({ id, status: 404, type: "application/json", at: 1, of: 2, body: text("gone\"}") });
  bridge.answer({ id, status: 404, type: "application/json", at: 0, of: 2, body: text('{"error":"') });
  const got = await response;
  assert.deepEqual([got.status, got.headers.get("content-type"), await got.json()], [404, "application/json", { error: "gone" }]);
});

test("nobody else gets in", async (t) => {
  const { bridge, asked, get } = await door(t);
  bridge.here(1);
  for (const token of ["", "wrong", "x".repeat(bridge.token.length), "é".repeat(bridge.token.length)]) {
    const status = await get("/chat", { token: encodeURIComponent(token) }).then(({ status }) => status);
    assert.equal(status, 403);
  }
  assert.equal((await fetch(bridge.endpoint + "/pages/key/api/v1/environments/e/files/a.html")).status, 403);
  assert.equal((await get("/chat", { method: "DELETE" })).status, 405);
  // A page on the web whose name leads to this Mac.
  const { request } = await import("node:http");
  const status = await new Promise((done) => request(bridge.endpoint + "/chat", { headers: { host: "evil.example", "x-bb-plugin-token": bridge.token } }, (response) => done((response.resume(), response.statusCode))).end());
  assert.equal(status, 403);
  assert.deepEqual(asked, []);
});

test("a page finds its files without a token, and only by reading", async (t) => {
  const { bridge, next } = await door(t);
  bridge.here(1);
  const file = fetch(bridge.pages + "/api/v1/environments/e/files/a.css");
  const { id, url, page } = await next();
  assert.deepEqual([url, page], ["/api/v1/environments/e/files/a.css", true]);
  bridge.answer({ id, status: 200, type: "text/css", at: 0, of: 1, body: text("p{}") });
  assert.equal(await (await file).text(), "p{}");
  assert.equal((await fetch(bridge.pages + "/api/v1/environments/e/files/a.css", { method: "POST" })).status, 405);
});

test("pages read the files of threads, and nothing else of bb", () => {
  const base = "http://127.0.0.1:1";
  assert.equal(pageAddress("/api/v1/environments/e/files/a/b.css?x=1", base).href, base + "/api/v1/environments/e/files/a/b.css?x=1");
  assert.equal(pageAddress("/api/v1/threads/t/thread-storage/files/a.html", base).pathname, "/api/v1/threads/t/thread-storage/files/a.html");
  for (const url of ["/api/v1/threads", "/api/v1/environments/e/files/../../../threads", "/api/v1/environments/e/files/%2e%2e/%2e%2e/diff", "//evil.example/api/v1/environments/e/files/a", "/api/v1/environments/e/files/"]) {
    assert.throws(() => pageAddress(url, base), /Not a file of a page/, url);
  }
});

test("news and commands come on one long answer, which ends when the server is out of reach", async (t) => {
  const { bridge, dropped, get, next } = await door(t);
  assert.equal((await get("/events")).status, 503);
  bridge.here(5);
  assert.equal(bridge.command({ action: "open" }), false);
  const events = await get("/events"), reader = events.body.pipeThrough(new TextDecoderStream()).getReader();
  const read = async () => (await reader.read()).value;
  assert.equal(await read(), 'data: {"revision":5}\n\n');
  bridge.here(5);
  bridge.here(6);
  assert.equal(await read(), 'data: {"revision":6}\n\n');
  assert.equal(bridge.command({ action: "open" }), true);
  assert.equal(await read(), 'data: {"command":{"action":"open"}}\n\n');
  const waiting = get("/chat?id=t");
  await next();
  bridge.away();
  assert.equal(await read(), undefined);
  const late = await waiting;
  assert.deepEqual([late.status, await late.json()], [503, { error: "bb is out of reach" }]);
  assert.deepEqual(dropped, []);
});

test("nobody works for an answer that is not waited for any more", async (t) => {
  const { bridge, dropped, get, next } = await door(t);
  bridge.here(1);
  const stop = new AbortController();
  const gone = get("/chat", { signal: stop.signal }).catch(() => "gone");
  const { id } = await next();
  stop.abort();
  assert.equal(await gone, "gone");
  while (!dropped.length) await new Promise((done) => setTimeout(done, 2));
  assert.deepEqual(dropped, [id]);
  bridge.answer({ id, status: 200, type: "text/plain", at: 0, of: 1, body: "" });
});
