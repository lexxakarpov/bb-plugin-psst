import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { basename } from "node:path";
import { test } from "node:test";
import { files } from "../native/look.mjs";

for (const [file, swift] of files) {
  test(`${basename(file)} is what the plugins beside Psst say`, () => {
    assert.equal(readFileSync(file, "utf8"), swift, "Run: npm run look");
  });
}
