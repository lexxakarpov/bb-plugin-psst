import assert from "node:assert/strict";
import { test } from "node:test";
import { parseChain } from "bb-plugin-quiet-input/server";
import { defineSettings, monochromeIcons, readersOf, settingsPatch } from "../lib/settings.ts";

test("by default Claude reads the words, then Codex, then Gemini from either of its agents", () => {
  const { router } = defineSettings({ settings: { define: (settings) => settings } });
  assert.deepEqual(parseChain(router.default).map((key) => key.split("/")[0]), ["claude-code", "codex", "acp-gemini", "acp-antigravity"]);
});

test("a model reads the words, and Enter waits for it, until somebody wants it otherwise", () => {
  const { smartReading, sendAtOnce, router } = defineSettings({ settings: { define: (settings) => settings } });
  assert.deepEqual([smartReading.default, sendAtOnce.default], [true, false]);
  assert.deepEqual(settingsPatch.parse({ smartReading: false, sendAtOnce: true }), { smartReading: false, sendAtOnce: true });
  assert.equal(readersOf({ smartReading: true, router: router.default }), router.default);
  assert.equal(readersOf({ smartReading: false, router: router.default }), "");
  assert.equal(readersOf({ smartReading: true, router: " " }), "", "without a model nobody reads, either");
});

test("changed files and the pull request are in the field only after they were switched on", () => {
  const { showChanges, showPullRequest } = defineSettings({ settings: { define: (settings) => settings } });
  assert.deepEqual([showChanges.default, showPullRequest.default], [false, false]);
  assert.deepEqual(settingsPatch.parse({ showChanges: true, showPullRequest: true }), { showChanges: true, showPullRequest: true });
});

test("the dots have colours until somebody wants signs in one tone, and the setting speaks of the Mac alone", () => {
  const { monochrome } = defineSettings({ settings: { define: (settings) => settings } });
  assert.deepEqual([monochrome.type, monochrome.default, monochrome.label], ["boolean", false, "Monochrome icons"]);
  assert.deepEqual(settingsPatch.parse({ monochrome: true }), { monochrome: true });
  for (const one of ["both", "computer"]) assert.equal(settingsPatch.safeParse({ monochrome: one }).success, false);
  assert.match(monochromeIcons.description, /question mark .*exclamation mark .*screens without colours\.$/s);
  assert.doesNotMatch(monochromeIcons.description, /phone|tablet/i);
});

test("the window may switch the sidebar and set the reading time and its darkness, within bounds", () => {
  assert.deepEqual(settingsPatch.parse({ sidebar: true, readAfterSeconds: 12.5 }), { sidebar: true, readAfterSeconds: 12.5 });
  assert.equal(settingsPatch.safeParse({ readAfterSeconds: -1 }).success, false);
  assert.equal(settingsPatch.safeParse({ readAfterSeconds: 4000 }).success, false);
  assert.equal(settingsPatch.safeParse({ sidebar: "yes" }).success, false);
  assert.deepEqual(settingsPatch.parse({ widen: false }), { widen: false });
  for (const projectsFolder of ["~/work", "/Volumes/code"]) assert.deepEqual(settingsPatch.parse({ projectsFolder }), { projectsFolder });
  for (const projectsFolder of ["", "work", "./work"]) assert.equal(settingsPatch.safeParse({ projectsFolder }).success, false);
  assert.deepEqual(settingsPatch.parse({ darkness: 10 }), { darkness: 10 });
  assert.deepEqual(settingsPatch.parse({ shortcuts: "wide = command+b" }), { shortcuts: "wide = command+b" });
  assert.equal(settingsPatch.safeParse({ shortcuts: "x".repeat(4001) }).success, false);
  assert.deepEqual(settingsPatch.parse({ permissionMode: "auto" }), { permissionMode: "auto" });
  for (const permissionMode of ["project", "yolo"]) assert.equal(settingsPatch.safeParse({ permissionMode }).success, false);
  for (const buttons of ["none", "side, pin, archive", "rename"]) assert.deepEqual(settingsPatch.parse({ buttons }), { buttons });
  assert.equal(settingsPatch.safeParse({ buttons: "side, pin, archive, rename" }).success, false, "there is room for three");
  assert.deepEqual(settingsPatch.parse({ sortOrder: "stable" }), { sortOrder: "stable" });
  assert.equal(settingsPatch.safeParse({ sortOrder: "newest" }).success, false);
  for (const darkness of [-1, 11, 2.5]) assert.equal(settingsPatch.safeParse({ darkness }).success, false);
});
