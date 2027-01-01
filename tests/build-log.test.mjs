import assert from "node:assert/strict";
import { test } from "node:test";
import { failureOf } from "../lib/build-log.ts";

const red = "\x1b[1;31m", plain = "\x1b[0;0m";
const macro = "external macro implementation type 'SwiftUIMacros.StateMacro' could not be found for macro 'State()'; plugin for module 'SwiftUIMacros' not found";
/** As Xcode's `swift build` prints it: first that something failed, then every error twice, and its own call, pages long. */
const printed = [
  "Building for production...",
  "error: SwiftCompile normal arm64 failed with a nonzero exit code. Command line:     cd /private/tmp",
  ...[32, 33].flatMap((line) => [
    `/Users/somebody/.bb/psst/native/Sources/Psst/Composer.swift:${line}:6: ${red}error: ${plain}${macro}${plain}`,
    `${red}32 |${plain}     @State private var fold = Fold()`,
    `   |      \`- ${red}error: ${plain}${macro}${plain}`,
  ]),
  "/Users/somebody/.bb/psst/native/Sources/Psst/Ask.swift:5:45: error: cannot find '$query' in scope",
  "Failed frontend command:",
  "swift-frontend " + "-Xcc -I/some/folder ".repeat(1000),
  "error: Build failed",
].join("\n");

test("a build that failed says why, in the status and at the top of the log", () => {
  const { words, log } = failureOf(printed);
  assert.equal(words, `Psst could not be built: ${macro}.`);
  assert.deepEqual(log.split("\n").slice(0, 3), [`Sources/Psst/Composer.swift:32:6: ${macro}`, "Sources/Psst/Ask.swift:5:45: cannot find '$query' in scope", ""]);
  assert.ok(log.endsWith("error: Build failed") && log.length < 7000 && !log.includes("\x1b"));
});

test("an error without a place counts, too, but comes after those of the compiler", () => {
  assert.equal(failureOf("xcrun: error: unable to find utility \"swift\", not a developer tool or in PATH\n").words, "Psst could not be built: unable to find utility \"swift\", not a developer tool or in PATH.");
  assert.equal(failureOf("error: no space left\nA.swift:1:2: error: wrong type\n").words, "Psst could not be built: wrong type.");
  const long = failureOf(`A.swift:1:2: error: ${"long ".repeat(100)}`).words;
  assert.ok(long.length < 240 && long.endsWith("long…"));
});

test("without an error that is known as one, the end of the output has to do", () => {
  assert.deepEqual(failureOf("Psst.app: code object is not signed at all\n"), { words: "Psst could not be built.", log: "Psst.app: code object is not signed at all\n" });
  assert.equal(failureOf("").words, "Psst could not be built.");
  assert.equal(failureOf("error: Build failed\n").words, "Psst could not be built.");
});
