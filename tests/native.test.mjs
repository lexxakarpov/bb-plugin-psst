import assert from "node:assert/strict";
import { test } from "node:test";
import { checkTools, Missing } from "../lib/native-service.ts";

const mac = ({ system = "26.3", folder = "/Library/Developer/CommandLineTools", swift = "Apple Swift version 6.3.3 (swiftlang)" } = {}) => async (file) => {
  if (file.endsWith("sw_vers")) return { stdout: system + "\n" };
  if (file.endsWith("xcode-select")) {
    if (!folder) throw new Error("unable to get active developer directory");
    return { stdout: folder + "\n" };
  }
  if (!swift) throw Object.assign(new Error("exit 69"), { stderr: "x\nYou have not agreed to the Xcode license.\n" });
  return { stdout: swift };
};
const there = () => true;

test("what a Mac lacks for the build is said in words, with what to do about it", async () => {
  await checkTools(mac(), there);
  for (const swift of ["swift-driver version: 1.1 Apple Swift version 6.10", "Swift version 7.0", "something new"]) await checkTools(mac({ swift }), there);
  const cases = [
    [mac({ system: "15.6.1" }), there, /needs macOS 26 or later. This Mac has 15.6.1/],
    [mac({ folder: null }), there, /xcode-select --install/],
    [mac(), () => false, /xcode-select --install/],
    [mac({ swift: "Apple Swift version 6.1 (swiftlang)" }), there, /too old: they have Swift 6.1, and Psst needs 6.2.*Software Update/],
    [mac({ swift: null }), there, /You have not agreed to the Xcode license/],
  ];
  for (const [run, exists, words] of cases) await assert.rejects(checkTools(run, exists), (error) => error instanceof Missing && words.test(error.message));
});

test("nobody asks for the compiler on a Mac without one, because that would open a window of macOS", async () => {
  const asked = [], run = mac({ folder: null });
  await assert.rejects(checkTools((file, args) => (asked.push(file), run(file, args)), there));
  assert.deepEqual(asked.filter((file) => file.endsWith("xcrun")), []);
});
