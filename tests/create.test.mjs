import assert from "node:assert/strict";
import { test } from "node:test";
import { createThread } from "../lib/http.ts";

test("a new thread works in the folder of its project, never in a worktree", async () => {
  const asked = [];
  const bb = { sdk: { threads: { spawn: async (request) => (asked.push(request.environment), { id: "thr" }) } } };
  const state = { projects: [{ id: "repo", personal: false, hostId: "mac" }, { id: "mine", personal: true }], tags: () => [], schedule() {} };
  for (const projectId of ["repo", "mine"]) await createThread(bb, state, { projectId, text: "привет", images: [] });
  assert.deepEqual(asked.map(({ hostId, workspace }) => [hostId, workspace.type]), [["mac", "unmanaged"], [undefined, "personal"]]);
});
