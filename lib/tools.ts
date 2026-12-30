import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { userInfo } from "node:os";
import { promisify } from "node:util";

const MACOS = 26;
const SWIFT = [6, 2] as const;

/** What this Mac lacks, in words for its owner. Whoever hears it asks again and again: once it is there, all goes on by itself. */
export class Missing extends Error {}
/** Nothing has to be done about it. It will run there by itself one day. */
export class Waiting extends Missing {}

export type Run = (file: string, args: string[]) => Promise<{ stdout: string }>;
export const run: Run = promisify(execFile);
const silent = () => ({ stdout: "" });

/** Building needs macOS 26 and the Command Line Tools of Apple that came with it. */
export async function checkTools(ask: Run = run, exists = existsSync) {
  const system = (await ask("/usr/bin/sw_vers", ["-productVersion"])).stdout.trim();
  if (Number.parseInt(system) < MACOS) throw new Missing(`Psst needs macOS ${MACOS} or later. This Mac has ${system}.`);
  // Without the tools `xcrun` opens a window of macOS. This one only says where they are.
  const folder = (await ask("/usr/bin/xcode-select", ["-p"]).catch(silent)).stdout.trim();
  if (!folder || !exists(folder)) {
    throw new Missing("Psst is built on your Mac and needs the Command Line Tools of Apple. Run this in the Terminal: xcode-select --install");
  }
  const swift = await ask("/usr/bin/xcrun", ["swift", "--version"]).catch((error: { stderr?: string }) => {
    throw new Missing("The developer tools of this Mac do not work. " + (error.stderr ?? "").trim().split("\n").at(-1));
  });
  const [version, major, minor] = /(\d+)\.(\d+)/.exec(swift.stdout.split("Swift version ")[1] ?? "") ?? [];
  if (Number(major) < SWIFT[0] || (Number(major) === SWIFT[0] && Number(minor) < SWIFT[1])) {
    throw new Missing(`The Command Line Tools of Apple on this Mac are too old: they have Swift ${version}, and Psst needs ${SWIFT.join(".")}. Update them in System Settings, General, Software Update.`);
  }
}

/** An app needs somebody who is signed in, and not only a Mac that is on. */
export async function checkSomebodyThere(ask: Run = run) {
  const { stdout } = await ask("/usr/bin/stat", ["-f", "%Su", "/dev/console"]).catch(silent);
  if (stdout.trim() !== userInfo().username) throw new Waiting("It starts as soon as you sign in on this Mac.");
}
