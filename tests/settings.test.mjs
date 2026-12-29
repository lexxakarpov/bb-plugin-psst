import assert from "node:assert/strict";
import { test } from "node:test";
import { settingsPatch } from "../lib/settings.ts";

test("the window may switch the sidebar and set the reading time and its darkness, within bounds", () => {
  assert.deepEqual(settingsPatch.parse({ sidebar: true, readAfterSeconds: 12.5 }), { sidebar: true, readAfterSeconds: 12.5 });
  assert.equal(settingsPatch.safeParse({ readAfterSeconds: -1 }).success, false);
  assert.equal(settingsPatch.safeParse({ readAfterSeconds: 4000 }).success, false);
  assert.equal(settingsPatch.safeParse({ sidebar: "yes" }).success, false);
  assert.deepEqual(settingsPatch.parse({ widen: false }), { widen: false });
  assert.deepEqual(settingsPatch.parse({ darkness: 10 }), { darkness: 10 });
  assert.deepEqual(settingsPatch.parse({ shortcuts: "wide = command+b" }), { shortcuts: "wide = command+b" });
  assert.equal(settingsPatch.safeParse({ shortcuts: "x".repeat(4001) }).success, false);
  for (const darkness of [-1, 11, 2.5]) assert.equal(settingsPatch.safeParse({ darkness }).success, false);
});
