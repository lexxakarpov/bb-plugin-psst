import assert from "node:assert/strict";
import { test } from "node:test";
import { readPage } from "../lib/media.ts";

/** A bb with one thread, whose folder is on this machine. */
function bb(contents, hostId = "mac") {
  return {
    server: { loopbackBaseUrl: "http://127.0.0.1:38886" },
    sdk: {
      system: { config: async () => ({ primaryHostId: "mac" }) },
      threads: {
        get: async () => ({ projectId: "p1", environment: { id: "e 1", path: "/w/robot", hostId } }),
        storageLocation: async () => ({ storageRootPath: "/data/t1", hostId: "mac" }),
      },
      files: {
        read: async ({ path }) => {
          if (contents[path] === undefined) throw Object.assign(new Error("HTTP 404"), { status: 404 });
          return { content: contents[path], contentEncoding: "utf8", mimeType: "text/html" };
        },
      },
    },
  };
}
const read = (host, source, path) => readPage(host, { threadId: "t1", source, path });

test("a page comes with its place on the disk and the address a browser finds it at", async () => {
  const host = bb({ "/data/t1/history/my page.html": "<p>1", "/w/robot/a.html": "<p>2" });
  assert.deepEqual(await read(host, "thread-storage", "history/my page.html"), {
    markdown: false, content: "<p>1", path: "/data/t1/history/my page.html", here: true,
    base: "http://127.0.0.1:38886/api/v1/threads/t1/thread-storage/files/history/my%20page.html",
  });
  assert.deepEqual(await read(host, "workspace", "a.html"), {
    markdown: false, content: "<p>2", path: "/w/robot/a.html", here: true,
    base: "http://127.0.0.1:38886/api/v1/environments/e%201/files/a.html",
  });
});

test("a page on another machine is not on this Mac", async () => {
  assert.equal((await read(bb({ "/w/robot/a.html": "" }, "server"), "workspace", "a.html")).here, false);
});

test("an app on another Mac finds the files of a page through its own door", async () => {
  const caller = { mac: "laptop", pages: "http://127.0.0.1:5000/pages/key" };
  const { base, here } = await readPage(bb({ "/w/robot/a.html": "" }, "laptop"), { threadId: "t1", source: "workspace", path: "a.html" }, caller);
  assert.deepEqual([base, here], ["http://127.0.0.1:5000/pages/key/api/v1/environments/e%201/files/a.html", true]);
});

test("a page outside the folder of the thread is not read", async () => {
  await assert.rejects(read(bb({ "/w/b.html": "" }), "workspace", "../b.html"), /outside/);
});
