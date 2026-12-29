import type { ExperimentalHostRpcContext, ExperimentalHostWorkerLease } from "@get-bb/plugin-sdk";
import { chmod, mkdir, rm, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { Bridge } from "./bridge.ts";
import type { farSignals } from "./far-contract.ts";
import { fingerprint, NativeService, sourceFiles } from "./native-service.ts";

type Context = ExperimentalHostRpcContext<typeof farSignals>;

const TICK = 10_000;
/** The server says every ten seconds that it is there. */
const AWAY_AFTER = 4;
/** Half an hour. Perhaps the plugin was removed while this Mac was away, and nobody will ever call again. */
const GONE_AFTER = 180;

/** Psst on a Mac that the server is not on: builds the app from what the server sends, keeps it running, and connects the two. */
export class FarMac {
  readonly bridge: Bridge;
  readonly native: NativeService;
  private readonly context: Context;
  private readonly timer: NodeJS.Timeout;
  private running?: { stop: AbortController; done: Promise<void>; lease: ExperimentalHostWorkerLease };
  /** Ticks since the server was heard. The hours a Mac sleeps are none. */
  private silent = 0;
  private print = "";
  private queue: Promise<unknown> = Promise.resolve();

  constructor(context: Context) {
    this.context = context;
    const send = context.experimental_emitSignal;
    this.bridge = new Bridge(
      (ask) => void send("ask", ask).catch(() => {}),
      (id) => void send("drop", { id }).catch(() => {}),
    );
    this.native = new NativeService(
      {
        dir: () => context.experimental_paths.dataDir,
        root: () => this.root,
        door: async () => ({ endpoint: this.bridge.endpoint, token: this.bridge.token }),
        log: (message) => void send("log", { message }).catch(() => {}),
      },
      () => void send("now", this.native.state).catch(() => {}),
    );
    this.timer = setInterval(() => {
      if (++this.silent === AWAY_AFTER) this.bridge.away();
      if (this.silent === GONE_AFTER) void this.leave();
    }, TICK);
    this.timer.unref();
  }

  private get root() {
    return join(this.context.experimental_paths.dataDir, "native");
  }

  /** Whether it has the sources with this fingerprint. */
  private async has(print: string) {
    return this.print === print || fingerprint(await sourceFiles(this.root).catch(() => ({}))) === print;
  }
  /** Only what is new is written: the compiler goes by the dates of the files. */
  private async write(files: Record<string, string>) {
    const old = await sourceFiles(this.root).catch((): Record<string, string> => ({}));
    for (const path of Object.keys(old)) if (!(path in files)) await rm(join(this.root, path), { force: true });
    for (const [path, text] of Object.entries(files)) {
      if (!/^[\w+-][\w+.-]*(\/[\w+-][\w+.-]*)*$/.test(path)) throw new Error(`Not a source of Psst: ${path}`);
      if (old[path] === text) continue;
      const place = join(this.root, path);
      await mkdir(dirname(place), { recursive: true });
      await writeFile(place, text);
      if (path.endsWith(".sh")) await chmod(place, 0o755);
    }
  }

  /** Coming and going one after the other: what is switched off while it is still coming must not stay. */
  private inTurn<T>(task: () => Promise<T>) {
    const next = this.queue.then(task);
    this.queue = next.catch(() => {});
    return next;
  }

  keep(wish: { print: string; files: Record<string, string> | null; revision: number }, context: Context) {
    this.silent = 0;
    return this.inTurn(() => this.come(wish, context));
  }
  private async come({ print, files, revision }: Parameters<FarMac["keep"]>[0], context: Context) {
    await this.bridge.open();
    this.bridge.here(revision);
    if (files) await this.write(files);
    const needs = !(await this.has(print));
    if (!needs) {
      const news = this.print !== "" && this.print !== print;
      this.print = print;
      this.start(context);
      if (news) void this.native.control("restart").catch(() => {});
    }
    return { needs, now: this.native.state, pages: this.bridge.pages };
  }

  private start(context: Context) {
    if (this.running) return;
    const stop = new AbortController();
    this.running = { stop, lease: context.experimental_retainWorker(), done: this.native.run(stop.signal, () => true) };
  }

  /** The app ends, and everything that keeps the worker alive. */
  leave() {
    return this.inTurn(async () => {
      const { running } = this;
      this.running = undefined;
      running?.stop.abort();
      await running?.done;
      await running?.lease.dispose();
    });
  }
  async close() {
    clearInterval(this.timer);
    await this.leave();
    this.bridge.close();
  }
}
