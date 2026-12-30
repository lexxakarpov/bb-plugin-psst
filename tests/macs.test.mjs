import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { experimental_createHostEntryHarness as harness } from "@get-bb/plugin-sdk/testing/host";
import { Macs } from "../lib/macs.ts";
import { News } from "../lib/news.ts";
import { printOf } from "../lib/sources.ts";

const until = async (fits) => {
  for (let tries = 0; !fits(); tries++) {
    if (tries > 2000) throw new Error("It did not happen");
    await new Promise((done) => setTimeout(done, 5));
  }
};
const host = (id, more) => ({ id, name: id, type: "persistent", status: "connected", os: { family: "macos", version: "26.3" }, ...more });

/** A bb on Linux with these machines, and what is said to their workers. */
function setup({ hosts, answer = {}, on = true, base = "http://127.0.0.1:1", kept = {}, platform = "linux" }) {
  const said = [], heard = {}, kv = { ...kept };
  const running = { state: "running", first: false, problem: null, pid: 7 };
  const bb = {
    pluginId: "psst",
    server: { loopbackBaseUrl: base },
    log: { debug() {}, warn() {}, error: (message) => said.push(["log", message]) },
    storage: { kv: { get: async (key) => kv[key] ?? null, set: async (key, value) => void (kv[key] = value) } },
    sdk: { hosts: { list: async () => hosts }, system: { config: async () => ({ primaryHostId: "server" }) }, plugins: { token: async () => ({ token: "secret" }) } },
    hosts: {
      experimental_client: () => ({
        call: async (method, input, { hostId }) => {
          said.push([hostId, method, input]);
          return answer[method] ? answer[method](input, hostId) : { keep: { needs: false, now: running, pages: "http://127.0.0.1:2/pages/key" }, tell: { heard: true }, control: { now: running } }[method] ?? {};
        },
        experimental_onSignal: (signal, run) => (heard[signal] = run),
        experimental_onWorkerExit: (run) => (heard.exit = run),
      }),
    },
  };
  const wish = { on }, news = new News();
  let changes = 0, moves = 0;
  const macs = new Macs(bb, { enabled: () => wish.on, news, changed: () => changes++, moved: () => moves++ }, platform);
  macs.sources = { print: "print", files: { "Package.swift": "x" } };
  const calls = (method) => said.filter(([, name]) => name === method).map(([hostId]) => hostId);
  return { macs, said, heard, calls, wish, news, kv, moves: () => moves, hosts };
}
const states = (macs) => macs.told.macs.map(({ name, state }) => name + " " + state);

test("Psst comes to every Mac that is connected to bb, wherever bb itself runs", async () => {
  const { macs, calls, hosts, moves } = setup({
    hosts: [host("server", { os: { family: "linux", version: "6.1" } }), host("laptop"), host("old", { os: { family: "macos", version: "15.6" } }), host("asleep", { status: "disconnected" }), host("box", { os: { family: "linux", version: "6.1" } })],
  });
  assert.deepEqual(macs.told, { macs: [], problem: null });
  await macs.look();
  await until(() => states(macs)[0] === "laptop running");
  assert.deepEqual(states(macs), ["laptop running", "old waiting"]);
  assert.match(macs.told.macs[1].problem, /macOS 26/);
  assert.deepEqual(calls("keep"), ["laptop"]);
  // It has gone to sleep.
  hosts[1].status = "disconnected";
  await macs.look();
  assert.deepEqual(states(macs), ["old waiting"]);
  // And the agents on it with it.
  assert.equal(moves(), 2);
});

test("without a Mac it says what to do", async () => {
  const { macs } = setup({ hosts: [host("server", { os: { family: "linux", version: "6.1" } })] });
  await macs.look();
  assert.match(macs.told.problem, /needs a Mac. Connect yours/);
  await assert.rejects(macs.command({ action: "open" }, null, null), /needs a Mac/);
});

test("the sources go only to a Mac that does not have them", async () => {
  let has = false;
  const keep = ({ files }) => (files && (has = true), { needs: !has, now: { state: "building", first: true, problem: null, pid: null }, pages: "" });
  const { macs, said } = setup({ hosts: [host("laptop")], answer: { keep } });
  const files = () => said.filter(([, method]) => method === "keep").map(([, , { files }]) => files !== null);
  await macs.look();
  await until(() => files().length === 2);
  await macs.look();
  await until(() => files().length === 3);
  assert.deepEqual(files(), [false, true, false]);
});

test("one Mac can do without it, and that is remembered", async () => {
  const { macs, calls, kv, wish } = setup({ hosts: [host("a"), host("b")] });
  await macs.look();
  await until(() => calls("keep").length === 2);
  await macs.turn("a", false);
  assert.deepEqual([calls("leave"), kv["macs.off"], states(macs)], [["a"], ["a"], ["a off", "b running"]]);
  assert.deepEqual(macs.told.macs.map(({ on }) => on), [false, true]);
  await macs.look();
  await until(() => calls("keep").length === 3);
  assert.equal(calls("keep")[2], "b");
  // Off for all, and on again: one that was switched off by itself stays so.
  wish.on = false;
  await macs.switched();
  assert.deepEqual(states(macs), ["a off", "b off"]);
  wish.on = true;
  await macs.switched();
  assert.deepEqual(states(macs), ["a off", "b running"]);
});

test("a command goes where the user is, or to the Mac that is named", async () => {
  const { macs, said, calls } = setup({ hosts: [host("a"), host("b", { name: "Büro" })] });
  await macs.look();
  await until(() => states(macs).join() === "a running,Büro running");
  const open = { action: "open" };
  assert.equal(await macs.command(open, null, "b"), true);
  await macs.command(open, null, "server");
  await macs.command(open, "büro", "a");
  assert.deepEqual(calls("tell"), ["b", "a", "b"]);
  assert.deepEqual(said.at(-1)[2].command, open);
  await assert.rejects(macs.command(open, "c", null), /no Mac called “c”. There is: a, Büro/);
});

test("many changes at once are told as few", async () => {
  let go;
  const { macs, calls, news, said } = setup({ hosts: [host("a")], answer: { tell: () => new Promise((done) => (go = () => done({ heard: false }))) } });
  news.bump();
  assert.deepEqual(calls("tell"), []);
  await macs.look();
  await until(() => states(macs)[0] === "a running");
  for (let count = 0; count < 5; count++) news.bump();
  assert.equal(calls("tell").length, 1);
  go();
  await until(() => calls("tell").length === 2);
  assert.equal(said.at(-1)[2].revision, news.revision);
  go();
  await new Promise((done) => setTimeout(done, 20));
  assert.equal(calls("tell").length, 2);
});

test("from the app on a far Mac to the server and back, through the worker there", async (t) => {
  const dataDir = mkdtempSync(join(tmpdir(), "psst-far-"));
  const served = [];
  const server = createServer(async (request, response) => {
    let body = "";
    for await (const chunk of request) body += chunk;
    served.push([request.method, request.url, request.headers["x-bb-plugin-token"], request.headers["x-psst-mac"], request.headers["x-psst-pages"], body]);
    if (request.url.endsWith("/slow")) return;
    response.writeHead(request.url.includes("gone") ? 404 : 200, { "content-type": "application/json" }).end(JSON.stringify({ long: "é".repeat(3_000_000) }));
  });
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  const { default: entry } = await import("../host.ts");
  const far = harness(entry, { experimental_paths: { dataDir, tempDir: dataDir } });
  t.after(async () => {
    await far.experimental_dispose();
    server.closeAllConnections();
    server.close();
    rmSync(dataDir, { recursive: true, force: true });
  });

  // Its build fails at once, so no app starts here.
  const files = { "Package.swift": "x", "Info.plist": "x", "build.sh": "echo no compiler; exit 1", "certificate.sh": "", "Sources/Psst/App.swift": "x" };
  const { macs, heard, said, news } = setup({
    hosts: [host("laptop")],
    base: `http://127.0.0.1:${server.address().port}`,
    answer: new Proxy({}, { get: (_, method) => (input) => far.experimental_call(method, input) }),
  });
  macs.sources = { print: printOf(files), files };
  // The harness only collects what the worker says.
  let told = 0;
  const pump = setInterval(() => {
    for (const { signal, payload } of far.experimental_getSignals().slice(told)) (told++, heard[signal]({ hostId: "laptop", payload }));
  }, 2);
  t.after(() => clearInterval(pump));

  await macs.look();
  await until(() => states(macs)[0] === "laptop failed");
  assert.equal(readFileSync(join(dataDir, "native/Sources/Psst/App.swift"), "utf8"), "x");
  assert.equal(far.experimental_getRetainedWorkerLeaseCount(), 1);
  await until(() => said.some(([who, message]) => who === "log" && /^laptop: native build failed/.test(message)));

  // What the app would do.
  const pages = macs.far.get("laptop").pages, { origin } = new URL(pages);
  assert.equal((await fetch(origin + "/chat")).status, 403);
  const page = await fetch(pages + "/api/v1/environments/e/files/a.js");
  assert.equal((await page.json()).long.length, 3_000_000);
  assert.deepEqual(served, [["GET", "/api/v1/environments/e/files/a.js", undefined, undefined, undefined, ""]]);
  assert.equal((await fetch(pages + "/api/v1/threads")).status, 502);
  assert.equal(served.length, 1);
  assert.equal(await macs.command({ action: "open" }, null, null), false);
  news.bump();

  // What is not among the new sources goes.
  delete files["Sources/Psst/App.swift"];
  files["Sources/Psst/Main.swift"] = "y";
  macs.sources = { print: printOf(files), files };
  await macs.look();
  await until(() => existsSync(join(dataDir, "native/Sources/Psst/Main.swift")));
  assert.equal(existsSync(join(dataDir, "native/Sources/Psst/App.swift")), false);

  await macs.turn("laptop", false);
  assert.equal(far.experimental_getRetainedWorkerLeaseCount(), 0);
});

test("a far Mac reaches the routes of Psst, and nothing else of bb", async (t) => {
  const served = [];
  const server = createServer((request, response) => (served.push(request.url), response.end("{}")));
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => server.close());
  const { macs, heard, said } = setup({ hosts: [host("laptop")], base: `http://127.0.0.1:${server.address().port}` });
  await macs.look();
  const ask = async (url, method = "GET") => {
    const id = method + url;
    heard.ask({ hostId: "laptop", payload: { id, at: 0, of: 1, body: "", method, url, type: null, page: false } });
    const answer = () => said.find(([, name, input]) => name === "answer" && input.id === id);
    await until(answer);
    return answer()[2].status;
  };
  for (const url of ["/../../../threads", "/../../../../../api/v1/threads", "/%2e%2e/%2e%2e/%2e%2e/threads", "/..%2f..%2fthreads", "/state/../../../../threads", "/\\..\\..\\threads", "//evil.example/state", "/.", "/"]) {
    for (const method of ["GET", "POST"]) assert.equal(await ask(url, method), 502, url);
  }
  assert.deepEqual(served, []);
  assert.deepEqual([await ask("/state", "POST"), await ask("/chat?id=../../x")], [200, 200]);
  assert.deepEqual(served, ["/api/v1/plugins/psst/http/state", "/api/v1/plugins/psst/http/chat?id=../../x"]);
});

test("where it was switched off it does not start again with bb", async () => {
  const { macs } = setup({ hosts: [host("server"), host("laptop")], kept: { "macs.off": ["server", "laptop"] }, platform: "darwin" });
  const asked = [], stop = new AbortController();
  macs.near.run = async (_, enabled) => void asked.push(enabled());
  const running = macs.run(stop.signal);
  await until(() => macs.told.macs.length === 2);
  assert.deepEqual([asked, states(macs)], [[false], ["server off", "laptop off"]]);
  stop.abort();
  await running;
});
