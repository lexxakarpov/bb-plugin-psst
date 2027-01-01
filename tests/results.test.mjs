import assert from "node:assert/strict";
import { test } from "node:test";
import { readFile } from "../lib/files.ts";
import { hunksOf, Outcomes, pullAction } from "../lib/results.ts";

const workspace = (here, there = null) => ({ workspace: { workingTree: { state: "dirty_uncommitted", fileCount: here.length, files: here }, mergeBase: there && { mergeBaseBranch: "main", fileCount: there.length, files: there } } });
const card = { path: "src/pay/card.ts", status: "M", insertions: 1, deletions: 1 }, shells = { path: "shells.css", status: "A", insertions: 2, deletions: 0 };
const pull = (number, more) => ({ outcome: "available", pullRequest: { number, title: "One tap", url: `https://github.com/example/shop/pull/${number}`, state: "open", attention: "ready_to_merge", mergeability: { state: "mergeable" }, ...more } });
const patch = `diff --git a/src/pay/card.ts b/src/pay/card.ts
index 1..2 100644
--- a/src/pay/card.ts
+++ b/src/pay/card.ts
@@ -12,3 +12,3 @@ export function Card()
 const a = 1;
-const b = 2;
+const b = 3;
\\ No newline at end of file
`;

/** A bb whose plugins for Git and GitHub answer like this, by environment. */
function shop({ git = {}, hub = {}, patches = {}, thread = { environmentId: "env", workEnvironmentIds: [] } } = {}) {
  const asked = [];
  const answers = { status: git, pullRequests: hub, patches };
  return {
    asked,
    server: { experimental_dataDir: "/data" },
    sdk: {
      system: { config: async () => ({ primaryHostId: "mac" }) },
      threads: { get: async () => ({ projectId: "p1", environment: { id: "env", path: "/w/shop", hostId: "mac" }, ...thread }) },
      files: { read: async ({ path }) => ({ content: "a {}\nb {}", contentEncoding: "utf8", mimeType: "text/css", sha256: "sha of " + path }) },
      plugins: {
        callRpc: async ({ pluginId, method, input }) => {
          asked.push([pluginId, method, input]);
          const all = answers[method];
          if (!all) return { message: "Done" };
          if (all instanceof Error) throw all;
          return Object.fromEntries(input.keys.flatMap((key) => (key in all ? [[key, all[key]]] : [])));
        },
      },
    },
  };
}
const both = () => ({ changes: true, pull: true });

test("nobody asks Git or GitHub for what is not wanted", async () => {
  const bb = shop({ git: { env: workspace([card]) }, hub: { env: pull(7) } });
  let shown = { changes: false, pull: false };
  const outcomes = new Outcomes(bb, () => shown);
  assert.deepEqual(await outcomes.read("t1"), { changes: null, pulls: [] });
  assert.deepEqual(bb.asked, []);
  shown = { changes: true, pull: false };
  const { changes, pulls } = await outcomes.read("t1");
  assert.deepEqual([changes.count, pulls, bb.asked.map(([, method]) => method)], [1, [], ["status"]]);
});

test("what GitHub has said is good for a while, unless it is asked anew or something was done with the pull request", async () => {
  const bb = shop({ git: { env: workspace([card, shells]) }, hub: { env: pull(7) } });
  const outcomes = new Outcomes(bb, both), asks = () => bb.asked.filter(([, method]) => method === "pullRequests").length;
  const { changes, pulls } = await outcomes.read("t1");
  assert.deepEqual([changes.files.map(({ name }) => name), pulls.map(({ number, says }) => [number, says])], [["card.ts", "shells.css"], [[7, "Ready to merge"]]]);
  await outcomes.read("t1");
  assert.equal(asks(), 1);
  await outcomes.read("t1", true);
  assert.equal(asks(), 2);
  await outcomes.act({ environmentId: "env", act: "squash" });
  assert.deepEqual(bb.asked.at(-1), ["bb--github-pr-status", "merge", { environmentId: "env", method: "squash" }]);
  await outcomes.read("t1");
  assert.equal(asks(), 3);
  assert.equal(pullAction.safeParse({ environmentId: "env", act: "delete" }).success, false);
});

test("without GitHub the changed files are still there, and a thread in several copies of its project has all its pull requests", async () => {
  const away = new Outcomes(shop({ git: { env: workspace([card]) }, hub: new Error("away") }), both);
  const { changes, pulls } = await away.read("t1");
  assert.deepEqual([changes.count, pulls], [1, []]);
  const wide = await new Outcomes(shop({ hub: { a: pull(7), b: pull(8) }, thread: { environmentId: null, workEnvironmentIds: ["a", "b"] } }), both).read("t1");
  assert.deepEqual([wide.changes, wide.pulls.map(({ number }) => number)], [null, [7, 8]]);
});

test("a patch is read without what Git says of the file", () => {
  assert.equal(hunksOf(patch), "⋯ 12  export function Card()\n const a = 1;\n-const b = 2;\n+const b = 3;");
  assert.equal(hunksOf("@@ -1 +1 @@\n-a\n+b\n@@ -9,2 +9,2 @@\n c\n-d\n+e\n"), "-a\n+b\n⋯ 9\n c\n-d\n+e");
  // All of it is new, or there is nothing to read.
  assert.equal(hunksOf("diff --git a/a b/a\nnew file mode 100644\n--- /dev/null\n+++ b/a\n@@ -0,0 +1 @@\n+a\n"), null);
  assert.equal(hunksOf("diff --git a/a.png b/a.png\nBinary files a/a.png and b/a.png differ\n"), null);
});

test("a changed file opens with what is new in it, and a new one as it is", async () => {
  const key = (path, target) => JSON.stringify(["env", target, false, path, "current"]);
  const bb = shop({ git: { env: workspace([card, shells]) }, patches: { [key(card.path, { type: "uncommitted" })]: { patch: { patch } } } });
  const open = (link, more) => readFile(bb, { threadId: "t1", link, changed: "1", ...more });
  const file = await open(card.path);
  assert.deepEqual([file.path, file.name, file.place, file.changed], ["/w/shop/src/pay/card.ts", "card.ts", "shop/src/pay", true]);
  assert.match(file.parts[0].text, /^```+diff\n⋯ 12 {2}export function Card\(\)\n const a = 1;\n-const b = 2;\n\+const b = 3;\n```+$/);
  assert.equal((await open(card.path, { known: file.mark })).parts, null);
  const whole = await open(shells.path);
  assert.deepEqual([whole.changed, whole.parts[0].text.includes("b {}")], [false, true]);
  // When all is committed, it is what the branch has of its own.
  const branch = shop({ git: { env: workspace([], [card]) }, patches: { [key(card.path, { type: "branch_committed", mergeBaseBranch: "main" })]: { patch: { patch, truncated: true } } } });
  const cut = await readFile(branch, { threadId: "t1", link: card.path, changed: "1" });
  assert.deepEqual([cut.changed, cut.parts.length], [true, 2]);
});
