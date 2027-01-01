import assert from "node:assert/strict";
import { test } from "node:test";
import { createThread } from "../lib/http.ts";

test("a new thread works in the folder of its project, or where it was asked to in a copy of its own", async () => {
  const asked = [];
  const bb = { sdk: { threads: { spawn: async (request) => (asked.push(request.environment), { id: "thr" }) } } };
  const state = { choices: { projects: [{ id: "repo", personal: false, hostId: "mac", repo: true }, { id: "plain", personal: false, hostId: "mac", repo: false }, { id: "mine", personal: true, repo: false }], models: [{ providerId: "claude-code", id: "opus", hosts: ["laptop"] }] }, tags: () => [], schedule() {} };
  for (const workspace of [undefined, "folder", "worktree"]) for (const projectId of ["repo", "plain", "mine"]) await createThread(bb, state, { projectId, text: "hello", attachments: [], workspace });
  const kinds = asked.map(({ hostId, workspace }) => [hostId, workspace.type].join(" "));
  const usual = ["mac unmanaged", "mac unmanaged", " personal"];
  assert.deepEqual(kinds, [...usual, ...usual, "mac managed-worktree", "mac unmanaged", " personal"]);
  assert.deepEqual(asked[6].workspace.baseBranch, { kind: "default" });
});

test("files go along with the words as bb has named them, and alone if there are no words", async () => {
  const asked = [];
  const bb = { sdk: { threads: { spawn: async (request) => (asked.push(request.input), { id: "thr" }) } } };
  const state = { choices: { projects: [{ id: "repo", personal: false, hostId: "mac" }], models: [{ providerId: "claude-code", id: "opus", hosts: ["laptop"] }] }, tags: () => [], schedule() {} };
  const plan = { type: "localFile", path: "plan-1.pdf", name: "übersicht.pdf", mimeType: "application/pdf", sizeBytes: 5 };
  await createThread(bb, state, { projectId: "repo", text: "have a look", attachments: [plan] });
  await createThread(bb, state, { projectId: "repo", text: "", attachments: [plan] });
  assert.deepEqual(asked, [[{ type: "text", text: "have a look", mentions: [] }, plan], [plan]]);
});

test("a task without a project goes to a machine that has its model", async () => {
  const spawned = [], bb = { sdk: { threads: { spawn: async (request) => (spawned.push(request), { id: "t" }) } } };
  const state = { choices: { projects: [{ id: "mine", personal: true }], models: [{ providerId: "claude-code", id: "opus", hosts: ["laptop"] }] }, tags: () => [], schedule() {} };
  for (const model of ["opus", undefined]) await createThread(bb, state, { projectId: "mine", text: "hello", attachments: [], providerId: "claude-code", model });
  assert.deepEqual(spawned.map(({ environment }) => environment.hostId), ["laptop", undefined]);
});

test("the agent may do what was chosen for it, and is as fast, and otherwise bb decides", async () => {
  const spawned = [], bb = { sdk: { threads: { spawn: async (request) => (spawned.push(request), { id: "t" }) } } };
  const state = { choices: { projects: [{ id: "repo", personal: false, hostId: "mac" }], models: [] }, tags: () => [], schedule() {} };
  for (const chosen of [{ permissionMode: "accept-edits", serviceTier: "fast" }, {}]) await createThread(bb, state, { projectId: "repo", text: "hello", attachments: [], ...chosen });
  assert.deepEqual(spawned.map(({ permissionMode, serviceTier }) => [permissionMode, serviceTier]), [["accept-edits", "fast"], [undefined, undefined]]);
  assert.deepEqual(["permissionMode", "serviceTier"].filter((name) => name in spawned[1]), []);
});
