import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { readFile, realpath, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { promisify } from "node:util";
import { run } from "./tools.ts";

/** Where the app finds bb, on its own Mac. */
export interface Door {
  endpoint: string;
  token: string;
}

async function until(fits: () => Promise<boolean>, patience: number) {
  for (const end = Date.now() + patience; Date.now() < end; await delay(100)) if (await fits()) return true;
  return false;
}

/** Psst.app, in the folder where it is made: how it is made, opened, found again and ended. */
export class App {
  private readonly folder: string;
  constructor(folder: string) {
    this.folder = folder;
  }
  private place(name: string) {
    return join(this.folder, name);
  }
  private get program() {
    return this.place("Psst.app/Contents/MacOS/Psst");
  }
  get exists() {
    return existsSync(this.program);
  }

  /** Whether it was made from the sources with this print. */
  async isFrom(print: string) {
    return this.exists && (await readFile(this.place("made-from"), "utf8").catch(() => "")) === print;
  }
  /** Takes minutes, and longer still if signing waits for an answer in a window of macOS. */
  async make(sources: string, print: string, signal: AbortSignal) {
    await promisify(execFile)("/bin/bash", [join(sources, "build.sh"), this.folder], {
      // Nothing of what bb itself runs with gets into the build.
      env: { HOME: process.env.HOME, LANG: "en_US.UTF-8", PATH: "/usr/bin:/bin:/usr/sbin:/sbin" },
      maxBuffer: 2 ** 24,
      signal,
    });
    await writeFile(this.place("made-from"), print);
  }

  /** The number of its process. The app writes it down, but numbers are given again: it counts only for a program from here. */
  async pid() {
    const pid = Number.parseInt(await readFile(this.place("psst.pid"), "utf8").catch(() => ""));
    if (!(pid > 1)) return null;
    const program = await run("/bin/ps", ["-wwo", "comm=", "-p", `${pid}`]).then(({ stdout }) => stdout.trim(), () => "");
    // macOS tells the real place, and the folder of bb may be a link to another disk.
    const own = program !== "" && (program === this.program || program === (await realpath(this.program).catch(() => "")));
    return own ? pid : null;
  }
  /** macOS opens it, and not bb: so it asks for the microphone in the name of Psst. */
  async open(door: Door) {
    const config = this.place("launch.json");
    // For its owner alone, and the app deletes it as soon as it has read it.
    await writeFile(config, "", { mode: 0o600 });
    await writeFile(config, JSON.stringify({ ...door, pidFile: this.place("psst.pid"), serverPid: process.pid }));
    await run("/usr/bin/open", ["-gn", this.place("Psst.app"), "--args", "--config", config]);
    await until(async () => (await this.pid()) !== null, 15_000);
    const pid = await this.pid();
    if (!pid) throw new Error("Psst did not start");
    return pid;
  }
  /** Asks it to end, and ends it if it does not. */
  async end() {
    for (const how of ["SIGTERM", "SIGKILL"] as const) {
      const pid = await this.pid();
      if (!pid) return;
      try {
        process.kill(pid, how);
      } catch {
        // It was faster.
      }
      await until(async () => (await this.pid()) === null, 2_000);
    }
  }
}
