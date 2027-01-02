import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { basename } from "node:path";
import { test } from "node:test";
import { curves, files } from "../native/look.mjs";

for (const [file, swift] of files) {
  test(`${basename(file)} is what the plugins beside Psst say`, () => {
    assert.equal(readFileSync(file, "utf8"), swift, "Run: npm run look");
  });
}

test("the arc of the question mark is the same part of a circle in the window as in bb", () => {
  // Every point that the curves go through is as far from the middle of the circle as its radius says.
  const [x0, y0, ...points] = JSON.parse(curves("M0-2a2 2 0 1 1-2 2")), on = [[x0, y0]];
  for (let at = 0; at < points.length; at += 6) on.push(points.slice(at + 4, at + 6));
  for (const [x, y] of on) assert.ok(Math.abs(Math.hypot(x, y) - 2) < 0.01, `${x} ${y}`);
  assert.deepEqual([on.length, on.at(-1)], [4, [-2, 0]], "the long way round, in quarters");
  assert.ok(on.some(([x]) => x > 1.9), "clockwise, over the right side");
});
