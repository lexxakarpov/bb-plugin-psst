import { setTimeout as delay } from "node:timers/promises";
import { App, type Door } from "./app.ts";
import { failureOf } from "./build-log.ts";
import type { NativeState } from "./native-status.ts";
import { printOf, readSources } from "./sources.ts";
import { checkSomebodyThere, checkTools, Missing, Waiting } from "./tools.ts";

const LOOK_EVERY = 5_000;
const FALLS = 5;

/** What the app needs to live: folders, and somebody to talk to. */
export interface Home {
  /** Its own folder, for the app, the build and the certificate. */
  folder(): string;
  sources(): string;
  door(): Promise<Door>;
  log(message: string): void;
}
export type Order = "start" | "stop" | "restart" | "rebuild";

/** Keeps Psst.app on this Mac the way it was last told to: there and up to date, or gone. */
export class Keeper {
  now: NativeState = { state: "off", first: false, problem: null, pid: null };
  private wanted = false;
  /** How often it had to be opened again since the last order. */
  private falls = 0;
  private making?: AbortController;
  private last: Promise<void> = Promise.resolve();
  private readonly home: Home;
  private readonly changed: () => void;

  constructor(home: Home, changed: () => void = () => {}) {
    this.home = home;
    this.changed = changed;
  }
  private get app() {
    return new App(this.home.folder());
  }

  /** Looks after it until the signal comes, and then the app goes, too. */
  async run(signal: AbortSignal, wanted: () => boolean) {
    signal.addEventListener("abort", () => this.making?.abort(), { once: true });
    if (wanted()) await this.order("restart").catch(() => {});
    while (await delay(LOOK_EVERY, true, { signal }).catch(() => false)) await this.look().catch(() => {});
    await this.order("stop").catch(() => {});
  }

  /** Comes back when it is done, or tells why it cannot be. */
  order(order: Order) {
    // What is no longer wanted need not be finished.
    if (order === "stop") this.making?.abort();
    return this.inTurn(async () => {
      this.wanted = order !== "stop";
      this.falls = 0;
      if (order === "stop") {
        await this.app.end();
        return this.be({ state: "off", problem: null, pid: null });
      }
      const pid = order === "start" ? await this.app.pid() : null;
      if (pid) this.be({ state: "running", problem: null, pid });
      else await this.bring(order === "rebuild");
    });
  }

  private look() {
    return this.inTurn(async () => {
      if (!this.wanted) return;
      const pid = await this.app.pid();
      if (pid) return this.be({ state: "running", problem: null, pid });
      if (this.falls++ < FALLS) return this.bring(false);
      this.wanted = false;
      this.be({ state: "failed", problem: this.now.problem ?? "Psst crashed five times in a row. Try: bb psst rebuild", pid: null });
    });
  }

  private async bring(anew: boolean) {
    const { app } = this;
    try {
      await checkSomebodyThere();
      const sources = this.home.sources(), print = printOf(await readSources(sources));
      if (anew || !(await app.isFrom(print))) await this.make(app, sources, print);
      // The old one stays until the new one is ready.
      await app.end();
      this.be({ state: "running", problem: null, pid: await app.open(await this.home.door()) });
    } catch (error) {
      const pid = await app.pid(), problem = error instanceof Error ? error.message : String(error);
      this.be(pid ? { state: "running", problem: null, pid } : { state: error instanceof Waiting ? "waiting" : "failed", problem, pid });
      // Waiting for the tools of Apple is no crash.
      if (error instanceof Missing) this.falls = 0;
      throw error;
    }
  }
  private async make(app: App, sources: string, print: string) {
    await checkTools();
    this.making = new AbortController();
    this.be({ state: "building", first: !app.exists, problem: null });
    try {
      await app.make(sources, print, this.making.signal);
    } catch (error) {
      if (this.making.signal.aborted) throw new Error("Psst was stopped before it was ready");
      const { stdout = "", stderr = "" } = error as { stdout?: string; stderr?: string };
      const failure = failureOf(stdout + stderr);
      this.home.log("native build failed\n" + failure.log);
      // The same sources would fail again, after minutes of work. Whoever has changed something says so.
      this.wanted = false;
      throw new Error(`${failure.words} Run “bb plugin logs psst” in a terminal on the bb server for details.`);
    } finally {
      this.making = undefined;
    }
  }

  private be(next: Partial<NativeState>) {
    const before = this.now;
    this.now = { ...before, ...next };
    if ((Object.keys(next) as (keyof NativeState)[]).some((key) => next[key] !== before[key])) this.changed();
  }
  /** One order after the other. */
  private async inTurn<T>(work: () => Promise<T>) {
    const before = this.last;
    let done = () => {};
    this.last = new Promise((resolve) => (done = resolve));
    await before;
    try {
      return await work();
    } finally {
      done();
    }
  }
}
