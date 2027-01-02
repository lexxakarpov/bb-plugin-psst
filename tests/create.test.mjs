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

test("a new thread works on the machine that was chosen, or in the files of another one", async () => {
  const asked = [], bb = { sdk: { threads: { spawn: async (request) => (asked.push(request), { id: "t" }) } } };
  const places = [{ hostId: "mac", repo: false }, { hostId: "server", repo: true }];
  const state = { choices: { projects: [{ id: "repo", personal: false, hostId: "mac", repo: false, places }, { id: "mine", personal: true }], models: [] }, tags: () => [], schedule() {} };
  const create = (more) => createThread(bb, state, { projectId: "repo", text: "hello", attachments: [], workspace: "worktree", ...more }).then(() => asked.at(-1));
  assert.deepEqual((await create({})).environment, { type: "host", hostId: "mac", workspace: { type: "unmanaged", path: null } });
  assert.deepEqual((await create({ hostId: "server" })).environment, { type: "host", hostId: "server", workspace: { type: "managed-worktree", baseBranch: { kind: "default" } } });
  assert.equal((await create({ projectId: "mine", hostId: "server" })).environment.hostId, "server");
  await assert.rejects(create({ hostId: "cloud" }), /no folder on that machine/);
  assert.deepEqual((await create({ environmentId: "env" })).environment, { type: "reuse", environmentId: "env" });
});

test("a subthread stands below its parent, and reports there or not", async () => {
  const asked = [], bb = { sdk: { threads: { spawn: async (request) => (asked.push(request), { id: "t" }) } } };
  const state = { choices: { projects: [{ id: "repo", personal: false, hostId: "mac" }], models: [] }, tags: () => [], schedule() {} };
  for (const parent of [{ threadId: "thr", reports: true }, { threadId: "thr", reports: false }, undefined]) await createThread(bb, state, { projectId: "repo", text: "hello", attachments: [], parent });
  assert.deepEqual(asked.map(({ parentThreadId, parentNotifications }) => [parentThreadId, parentNotifications]), [["thr", "auto"], ["thr", "off"], [undefined, undefined]]);
});
