import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { file, swift } from "../native/look.mjs";

test("the window looks as Quiet Sidebar says", () => {
  assert.equal(readFileSync(file, "utf8"), swift, "Run: npm run look");
});
