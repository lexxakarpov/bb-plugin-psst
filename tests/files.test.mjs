import assert from "node:assert/strict";
import { homedir } from "node:os";
import { test } from "node:test";
import { documentParts, placesOf, readBytes, readFile, readLink } from "../lib/files.ts";

const folder = "/w/robot";
/** A bb that has these files, by their full paths. */
function files(contents, { path = folder, hostId = "mac" } = {}) {
  const asked = [];
  return {
    asked,
    server: { experimental_dataDir: "/data" },
    sdk: {
      system: { config: async () => ({ primaryHostId: "mac" }) },
      threads: { get: async () => ({ projectId: "p1", environment: path && { id: "e", path, hostId } }) },
      hosts: {
        directory: async ({ hostId, path }) => {
          if (path && contents[path] !== 400) throw new Error("HTTP 400");
          return { directory: path ?? `/home/of ${hostId}`, entries: [], parent: null, roots: [] };
        },
      },
      files: {
        read: async (args) => {
          asked.push(args);
          const file = contents[args.path];
          if (file === undefined) throw Object.assign(new Error("HTTP 404"), { status: 404 });
          if (typeof file === "number") throw Object.assign(new Error("HTTP " + file), { status: file });
          return { contentEncoding: "utf8", mimeType: "text/plain", sha256: "sha of " + args.path, ...(typeof file === "string" ? { content: file } : file) };
        },
      },
    },
  };
}
const open = (bb, link, more, mac) => readFile(bb, { threadId: "t1", link, ...more }, mac);

test("a link says which file it is, and where in it", () => {
  const read = (link) => Object.values(readLink(link));
  assert.deepEqual(read("knowledge/plan.md"), ["knowledge/plan.md", null, null]);
  assert.deepEqual(read("src/a.ts:12"), ["src/a.ts", 12, null]);
  assert.deepEqual(read("src/a.ts:12:4"), ["src/a.ts", 12, null]);
  assert.deepEqual(read("src/a.ts:12-40"), ["src/a.ts", 12, null]);
  assert.deepEqual(read("src/a.ts#L12-L40"), ["src/a.ts", 12, null]);
  assert.deepEqual(read("plan.md#%D1%88%D0%B0%D0%B3-1"), ["plan.md", null, "шаг-1"]);
  assert.deepEqual(read("#second"), ["", null, "second"]);
  assert.deepEqual(read("file:///w/my%20notes.md"), ["/w/my notes.md", null, null]);
  assert.deepEqual(read("file://localhost/w/a.md"), ["/w/a.md", null, null]);
  assert.deepEqual(read("100%.md"), ["100%.md", null, null]);
  assert.deepEqual(read("a%3A12"), ["a:12", null, null]);
});

test("a path counts from the document it stands in, then from the folder of the thread", () => {
  assert.deepEqual(placesOf("a.md", folder), ["/w/robot/a.md"]);
  assert.deepEqual(placesOf("../a.md", folder, "/w/robot/docs/b.md"), ["/w/robot/a.md", "/w/a.md"]);
  assert.deepEqual(placesOf("/w/x.md", folder), ["/w/x.md", "/w/robot/w/x.md"]);
  assert.deepEqual(placesOf("/w/x.md", null), ["/w/x.md"]);
  assert.deepEqual(placesOf("~/x.md", folder), [homedir() + "/x.md"]);
  assert.deepEqual(placesOf("a.md", null), []);
  assert.deepEqual(placesOf("", folder, "/w/robot/b.md"), ["/w/robot/b.md"]);
});

test("a document comes as the parts of a message", async () => {
  const bb = files({ "/w/robot/knowledge/plan.md": "# Plan\n\n![map](img/map.png)\n\nGo." });
  assert.deepEqual(await open(bb, "knowledge/plan.md"), {
    path: "/w/robot/knowledge/plan.md", name: "plan.md", place: "robot/knowledge", mark: "sha of /w/robot/knowledge/plan.md", outside: false, here: true, attached: false, changed: false, at: null,
    parts: [{ kind: "text", text: "# Plan" }, { kind: "image", source: "absolute", path: "/w/robot/knowledge/img/map.png", alt: "map" }, { kind: "text", text: "Go." }],
  });
  assert.deepEqual(bb.asked, [{ path: "/w/robot/knowledge/plan.md", hostId: "mac" }]);
  const again = await open(bb, "knowledge/plan.md", { known: "sha of /w/robot/knowledge/plan.md" });
  assert.deepEqual([again.parts, again.outside], [null, false]);
});

test("what stands above a document and its HTML do not spoil it", () => {
  const text = (source) => documentParts(source, "/w/a.md").map((part) => part.text ?? part).join("|");
  assert.equal(text("---\nname: x\n---\n\n# Title"), "```yaml\nname: x\n```\n\n\n# Title");
  assert.equal(text("---\n---\n# Title"), "# Title");
  assert.equal(text("One<br>two <b>bold</b> <!-- no -->end"), "One  \ntwo bold end");
  assert.equal(text("| a |\n|---|\n| x<br>y |"), "| a |\n|---|\n| x y |");
  assert.equal(text("`<br>` and 1 < 2"), "`<br>` and 1 < 2");
  assert.deepEqual(documentParts('<p align="center"><img src="logo.png" alt="Logo"></p>', "/w/docs/a.md"), [{ kind: "image", source: "absolute", path: "/w/docs/logo.png", alt: "Logo" }]);
});

test("a link into a document leads to its heading, or to the words of the line", async () => {
  const bb = files({ "/w/robot/a.md": "# One\n\n## Шаг **два**: `x`\n\n| Name | What it is for |\n|---|---|\n| a | the longest one |\n\n- [x] done thing" });
  const at = async (link) => (await open(bb, link)).at;
  assert.deepEqual(await at("a.md#шаг-два-x"), { heading: "Шаг два: x" });
  assert.deepEqual(await at("a.md#%D1%88%D0%B0%D0%B3-%D0%B4%D0%B2%D0%B0-x"), { heading: "Шаг два: x" });
  assert.deepEqual(await at("a.md:3"), { text: "Шаг два: x" });
  assert.deepEqual(await at("a.md:7"), { text: "the longest one" });
  assert.deepEqual(await at("a.md:9"), { text: "done thing" });
  assert.equal(await at("a.md#nowhere"), null);
  assert.equal(await at("a.md:400"), null);
});

test("code comes as one block, whatever is in it", async () => {
  const bb = files({ "/w/robot/a.ts": "\n\nconst a = `x`;\r\nconst b = 1;\n", "/w/robot/b.txt": "````\nx\n````", "/w/robot/empty": "\n" });
  const code = await open(bb, "a.ts:4");
  assert.deepEqual([code.parts, code.at], [[{ kind: "text", text: "```\nconst a = `x`;\nconst b = 1;\n```" }], { line: 2 }]);
  assert.equal((await open(bb, "b.txt")).parts[0].text, "`````\n````\nx\n````\n`````");
  assert.deepEqual((await open(bb, "empty")).parts, []);
});

test("of a very long file there is the beginning, and it says so", async () => {
  const { parts } = await open(files({ "/w/robot/log": "a line of the log\n".repeat(40_000) }), "log");
  assert.ok(parts[0].text.length < 300_100 && parts[0].text.endsWith("a line of the log\n```"));
  assert.match(parts[1].text, /first 42 % of it/);
});

test("pictures are shown; pages, documents of other apps and what is too large go to this Mac", async () => {
  const binary = (mimeType) => ({ content: "AAAA", contentEncoding: "base64", mimeType });
  const bb = files({ "/w/robot/a.png": binary("image/png"), "/w/robot/a.pdf": binary("application/pdf"), "/w/robot/a.html": "<p>x", "/w/robot/film.mov": 413, "/w/robot/a.zip": "PK\0\0", "/w/robot/b.pdf": { content: "%PDF-1.4", mimeType: "application/pdf" } });
  assert.deepEqual((await open(bb, "a.png")).parts, [{ kind: "image", source: "absolute", path: "/w/robot/a.png", alt: "", mark: "sha of /w/robot/a.png" }]);
  for (const name of ["a.pdf", "a.html", "film.mov", "a.zip", "b.pdf"]) {
    const { outside, parts, path } = await open(bb, name);
    assert.deepEqual([outside, parts, path], [true, null, "/w/robot/" + name]);
  }
  // A folder: bb refuses to read it.
  const { outside } = await open(files({ [homedir()]: 400 }), homedir());
  assert.equal(outside, true);
});

test("what is on another machine is shown, or comes as a copy for another app", async () => {
  const contents = { "/w/robot/a.md": "x", "/w/robot/a.html": "<p>x", "/w/robot/a.zip": { content: "AAAA", contentEncoding: "base64", mimeType: null }, "/w/robot/film.mov": 413, "/w/robot/src": 400, "/home/of server/b.md": "y" };
  const bb = files(contents, { hostId: "server" });
  assert.equal((await open(bb, "a.md")).outside, false);
  assert.equal((await open(bb, "a.html")).parts[0].text, "```\n<p>x\n```");
  assert.deepEqual(bb.asked[0], { path: "/w/robot/a.md", hostId: "server" });
  const { outside, here, path } = await open(bb, "a.zip");
  assert.deepEqual([outside, here, path], [true, false, "/w/robot/a.zip"]);
  assert.deepEqual([...(await readBytes(bb, { threadId: "t1", path }))], [0, 0, 0]);
  assert.equal(bb.asked.at(-1).hostId, "server");
  await assert.rejects(open(bb, "film.mov"), /“film.mov” is on another machine, and too large/);
  await assert.rejects(open(bb, "src"), /“src” is on another machine, and a folder/);
  // Its home folder is not the one here.
  assert.equal((await open(bb, "~/b.md")).path, "/home/of server/b.md");
});

test("for an app on another Mac, “here” is that Mac", async () => {
  const contents = { "/w/robot/a.html": "<p>x", "/w/robot/src": 400, "/data/attachments/p1/x.pdf": { content: "AAAA", contentEncoding: "base64", mimeType: "application/pdf" } };
  const there = files(contents, { hostId: "laptop" });
  for (const link of ["a.html", "src"]) assert.deepEqual(await open(there, link, {}, "laptop").then(({ outside, here }) => [outside, here]), [true, true]);
  assert.equal((await open(files(contents), "a.html", {}, "laptop")).here, false);
  // What was sent with a message is with bb.
  const { outside, here } = await open(there, "x.pdf", { attached: "Plan.pdf" }, "laptop");
  assert.deepEqual([outside, here], [true, false]);
});

test("what is written like a place in a file may be its name", async () => {
  const bb = files({ "/w/robot/notes#1.md": "one", "/w/robot/12:30": "half past" });
  assert.equal((await open(bb, "notes#1.md")).name, "notes#1.md");
  assert.equal((await open(bb, "12:30")).name, "12:30");
  await assert.rejects(open(bb, "gone.md:3"), /There is no file gone.md/);
});

test("a thread without a folder still opens full paths", async () => {
  const bb = files({ "/w/a.md": "x" }, { path: null });
  assert.equal((await open(bb, "/w/a.md")).place, "/w");
  assert.deepEqual(bb.asked[0], { path: "/w/a.md", hostId: "mac" });
  await assert.rejects(open(bb, "a.md"), /There is no file a.md/);
});

test("what was sent with a message is read from where bb keeps it, wherever the thread works", async () => {
  const path = "-1--1798448170656-djjotz.md";
  const bb = files({ ["/data/attachments/p1/" + path]: "# Plan", "/w/robot/a.md": "x" }, { hostId: "server" });
  const about = ({ name, place, here, attached, outside }) => [name, place, here, attached, outside];
  const first = await open(bb, path, { attached: "Plan (1).md" });
  assert.deepEqual(about(first), ["Plan (1).md", "attached", true, true, false]);
  assert.deepEqual(bb.asked[0], { path: "/data/attachments/p1/" + path, hostId: "mac" });
  // Read again, it is only known by its path.
  assert.equal((await open(bb, first.path, { known: first.mark })).parts, null);
  assert.equal(bb.asked[1].hostId, "mac");
  // A file somewhere else that was sent by its full path.
  assert.deepEqual(about(await open(bb, "/w/robot/a.md", { attached: "a.md" })), ["a.md", "robot", false, false, false]);
  await assert.rejects(open(bb, "../../auth.json", { attached: "x" }), /not among the attachments/);
  await assert.rejects(open(bb, "gone.md", { attached: "gone.md" }), /There is no file gone.md/);
});
