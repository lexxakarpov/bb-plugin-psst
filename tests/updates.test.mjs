import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { Updates } from "../lib/updates.ts";

const version = (version) => ({ version, label: version, display: version });
const newer = [
  { id: "notes", outcome: "update-available", installed: version("1.0.0"), candidate: version("9.0.0") },
  { id: "psst", outcome: "update-available", installed: version("0.1.0"), candidate: version("0.2.0") },
];

function bb(results, jobs = []) {
  const asked = [], told = [];
  const plugins = {
    listUpdateResults: async () => { if (!results.now) throw new Error("busy"); return results.now; },
    experimental_startUpdate: async (args) => { asked.push(args); if (jobs[0] instanceof Error) throw jobs[0]; return { id: "job", state: "queued" }; },
    experimental_updateJobs: { get: async () => jobs.shift() },
  };
  const updates = new Updates({ pluginId: "psst", sdk: { plugins } }, () => told.push(updates.update && { ...updates.update }), 1);
  return { updates, asked, told };
}

test("a new version is told once, and only one of Psst itself", async () => {
  const results = { now: [newer[0], { id: "psst", outcome: "pinned", installed: version("0.1.0") }] };
  const { updates, told } = bb(results);
  await updates.refresh();
  assert.deepEqual([updates.update, told.length], [null, 0], "from a folder of one's own there are no updates");
  results.now = newer;
  await updates.refresh();
  await updates.refresh();
  assert.deepEqual(told, [{ version: "0.2.0", busy: false, problem: null }]);
  results.now = null;
  await updates.refresh();
  assert.equal(updates.update.version, "0.2.0", "no answer for once is no news");
  results.now = [{ id: "psst", outcome: "incompatible", installed: version("0.1.0") }];
  await updates.refresh();
  assert.equal(updates.update, null, "bb is too old for it");
});

test("bb gets exactly the version that was offered, and what goes wrong is told", async () => {
  const { updates, asked, told } = bb({ now: newer }, [{ state: "running", phase: "preparing" }, undefined, { state: "completed", result: { outcome: "rolled-back", detail: "It did not start." } }]);
  await assert.rejects(updates.start(), /no new version/);
  await updates.refresh();
  await updates.start();
  await updates.start();
  assert.deepEqual(asked, [{ pluginId: "psst", expectedVersion: "0.2.0" }]);
  await delay(50);
  assert.deepEqual(told.slice(1), [{ version: "0.2.0", busy: true, problem: null }, { version: "0.2.0", busy: false, problem: "It did not start." }]);
  const refused = bb({ now: newer }, [new Error("Another update is running")]);
  await refused.updates.refresh();
  await refused.updates.start();
  assert.deepEqual(refused.updates.update, { version: "0.2.0", busy: false, problem: "Another update is running" });
});
