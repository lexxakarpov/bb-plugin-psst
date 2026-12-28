import assert from "node:assert/strict";
import { test } from "node:test";
import { attach, givenName } from "../lib/attachments.ts";

test("only what models can see is sent as a picture", async () => {
  // As bb does it: every image is a picture.
  const upload = async ({ projectId, clientFile, filename, mimeType }) => ({
    sourceProjectId: projectId, type: mimeType.startsWith("image/") ? "localImage" : "localFile", path: "x-1-a", name: filename, mimeType, sizeBytes: clientFile.byteLength,
  });
  const bb = { sdk: { projects: { attachments: { upload } } } };
  const type = async (mimeType) => (await attach(bb, "p1", "x", mimeType, new Uint8Array(3))).type;
  assert.deepEqual(await Promise.all(["image/png", "image/webp", "image/svg+xml", "image/vnd.adobe.photoshop", "application/pdf"].map(type)), ["localImage", "localImage", "localFile", "localFile", "localFile"]);
  assert.deepEqual(await attach(bb, "p1", "übersicht.pdf", "application/pdf", new Uint8Array(3)), { type: "localFile", path: "x-1-a", name: "übersicht.pdf", mimeType: "application/pdf", sizeBytes: 3 });
});

test("what bb adds to a name is taken away again", () => {
  const names = ["plan-1798447874178-isyjp2.md", "Makefile-1798448170899-70wetv", ".env-1798448170825-qvky24", "a.tar-1798448171418-xr4aal.gz", "plan-2.md", "/w/plan.md"];
  assert.deepEqual(names.map(givenName), ["plan.md", "Makefile", ".env", "a.tar.gz", "plan-2.md", "plan.md"]);
});
