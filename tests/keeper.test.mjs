import assert from "node:assert/strict";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { App } from "../lib/app.ts";
import { printOf, readSources } from "../lib/sources.ts";

function place(t) {
  const folder = mkdtempSync(join(tmpdir(), "psst-app-"));
  t.after(() => rmSync(folder, { recursive: true, force: true }));
  return folder;
}
/** Sources whose build only puts a program there that waits. */
function made(t, build = 'mkdir -p "$1/Psst.app/Contents/MacOS"; printf "%s" "$SECRET$2" > "$1/env"; cp /bin/sleep "$1/Psst.app/Contents/MacOS/Psst"') {
  const sources = join(place(t), "native");
  mkdirSync(join(sources, "Sources/Psst"), { recursive: true });
  for (const [path, text] of Object.entries({ "Package.swift": "x", "Info.plist": "x", "certificate.sh": "x", "build.sh": build, "Sources/Psst/App.swift": "x", "Sources/notes.txt": "x" })) writeFileSync(join(sources, path), text);
  return sources;
}

test("the app is made anew when something in it has changed, and only then", async (t) => {
  const sources = made(t), files = await readSources(sources), print = printOf(files);
  assert.deepEqual(Object.keys(files).sort(), ["Info.plist", "Package.swift", "Sources/Psst/App.swift", "build.sh", "certificate.sh"]);
  assert.equal(printOf({ ...files, "certificate.sh": "y" }), print);
  assert.notEqual(printOf({ ...files, "Info.plist": "y" }), print);
  assert.notEqual(printOf({ ...files, "Sources/Psst/New.swift": "" }), print);
  const folder = place(t), app = new App(folder);
  assert.deepEqual([app.exists, await app.isFrom(print)], [false, false]);
  process.env.SECRET = "of bb";
  t.after(() => delete process.env.SECRET);
  await app.make(sources, print, AbortSignal.timeout(10_000));
  assert.deepEqual([app.exists, await app.isFrom(print), await app.isFrom("other")], [true, true, false]);
  assert.equal(readFileSync(join(folder, "env"), "utf8"), "", "the build knows nothing of what bb runs with");
});

test("a build that fails leaves no trace of being done, and one that is not wanted any more ends", async (t) => {
  const folder = place(t), app = new App(folder);
  await assert.rejects(app.make(made(t, "echo no compiler >&2; exit 1"), "print", AbortSignal.timeout(10_000)), (error) => error.stderr === "no compiler\n");
  assert.equal(existsSync(join(folder, "made-from")), false);
  const stop = new AbortController(), making = app.make(made(t, "sleep 20"), "print", stop.signal);
  setTimeout(() => stop.abort(), 100);
  const started = Date.now();
  await assert.rejects(making);
  assert.ok(Date.now() - started < 5_000);
});

test("only a process that runs from this folder is Psst, whatever number was written down", { skip: process.platform !== "darwin" }, async (t) => {
  const folder = place(t), app = new App(folder), { spawn } = await import("node:child_process");
  const note = (pid) => writeFileSync(join(folder, "psst.pid"), String(pid));
  assert.equal(await app.pid(), null);
  note(process.pid);
  assert.equal(await app.pid(), null, "that is this test");
  note("-1");
  assert.equal(await app.pid(), null);
  const program = join(folder, "Psst.app/Contents/MacOS/Psst");
  mkdirSync(join(folder, "Psst.app/Contents/MacOS"), { recursive: true });
  writeFileSync(program, readFileSync("/bin/sleep"));
  chmodSync(program, 0o755);
  const child = spawn(program, ["30"], { stdio: "ignore" }), gone = new Promise((done) => child.on("exit", done));
  t.after(() => child.kill("SIGKILL"));
  await new Promise((done, fail) => (child.on("spawn", done), child.on("error", fail)));
  note(child.pid);
  await new Promise((done) => setTimeout(done, 100));
  assert.equal(await app.pid(), child.pid);
  await app.end();
  await gone;
  assert.equal(await app.pid(), null);
});
