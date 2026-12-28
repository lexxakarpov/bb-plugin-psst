import assert from "node:assert/strict";
import { test } from "node:test";
import { createThread } from "../lib/http.ts";

test("a new thread works in the folder of its project, never in a worktree", async () => {
  const asked = [];
  const bb = { sdk: { threads: { spawn: async (request) => (asked.push(request.environment), { id: "thr" }) } } };
  const state = { projects: [{ id: "repo", personal: false, hostId: "mac" }, { id: "mine", personal: true }], tags: () => [], schedule() {} };
  for (const projectId of ["repo", "mine"]) await createThread(bb, state, { projectId, text: "hello", attachments: [] });
  assert.deepEqual(asked.map(({ hostId, workspace }) => [hostId, workspace.type]), [["mac", "unmanaged"], [undefined, "personal"]]);
});

test("files go along with the words as bb has named them, and alone if there are no words", async () => {
  const asked = [];
  const bb = { sdk: { threads: { spawn: async (request) => (asked.push(request.input), { id: "thr" }) } } };
  const state = { projects: [{ id: "repo", personal: false, hostId: "mac" }], tags: () => [], schedule() {} };
  const plan = { type: "localFile", path: "plan-1.pdf", name: "übersicht.pdf", mimeType: "application/pdf", sizeBytes: 5 };
  await createThread(bb, state, { projectId: "repo", text: "have a look", attachments: [plan] });
  await createThread(bb, state, { projectId: "repo", text: "", attachments: [plan] });
  assert.deepEqual(asked, [[{ type: "text", text: "have a look", mentions: [] }, plan], [plan]]);
});
