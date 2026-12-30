import type { BbPluginApi, ExperimentalHostClient } from "@get-bb/plugin-sdk";
import type { z } from "zod";
import { cut, farContract, farSignals, Pieces } from "./far-contract.ts";
import { Keeper } from "./keeper.ts";
import type { Macs as Told, MacState, NativeState } from "./native-status.ts";
import type { HelperCommand, News } from "./news.ts";
import { ownSources, printOf, readSources, type Sources } from "./sources.ts";

/** Which machines there are, and whether Psst still is on them. A Mac far away takes four times this for silence. */
const LOOK_EVERY = 10_000;
const MACOS = 26;
const OFF = "macs.off";
/** The one the server is on. Its real name is not known yet when the app starts there. */
export const NEAR = "server";
const NOWHERE = "Psst needs a Mac. Connect yours to this bb in Settings, Machines.";
const OLD = `It needs macOS ${MACOS} or later.`;

type Ask = z.infer<(typeof farSignals)["ask"]["payload"]>;
type Seen = { bytes: Buffer; mimeType: string };

/** A Mac that the server is not on. */
interface Far {
  id: string;
  name: string;
  now: NativeState;
  /** Where the app finds files for its pages. */
  pages: string;
  keeping: boolean;
  /** Being told that something has changed, and whether something has since. */
  telling: "no" | "now" | "again";
  asks: Map<string, { pieces: Pieces; stop: AbortController }>;
}
const OUT: NativeState = { state: "off", first: false, problem: null, pid: null };

interface Needs {
  enabled: () => boolean;
  news: News;
  changed: () => void;
  /** Other machines are connected now than a moment ago. */
  moved: () => void;
}

/** Psst on every Mac that is connected to bb: on the one of the server itself, and on others through their workers (far-mac.ts). */
export class Macs {
  /** On the Mac of the server. Null: it is none. */
  private readonly near: Keeper | null;
  private readonly bb: BbPluginApi;
  private readonly needs: Needs;
  private readonly host: ExperimentalHostClient<typeof farContract, typeof farSignals>;
  private readonly far = new Map<string, Far>();
  private off = new Set<string>();
  /** The machine of the server. */
  private primary: string | null = null;
  private name = "This Mac";
  private looked = false;
  /** The other machines that were connected the last time. */
  private others = "";
  private sources?: { print: string; files: Sources };

  constructor(bb: BbPluginApi, needs: Needs, platform: string = process.platform) {
    this.bb = bb;
    this.needs = needs;
    const door = async () => ({ endpoint: this.address("").href, token: await this.token() });
    this.near = platform === "darwin" ? new Keeper({ folder: () => bb.storage.experimental_directory(), sources: ownSources, door, log: (message) => bb.log.error(message) }, needs.changed) : null;

    this.host = bb.hosts.experimental_client({ contract: farContract, experimental_signals: farSignals });
    const from = (hostId: string, run: (mac: Far) => void) => {
      const mac = this.far.get(hostId);
      if (mac) run(mac);
    };
    this.host.experimental_onSignal("now", ({ hostId, payload }) => from(hostId, (mac) => this.set(mac, payload)));
    this.host.experimental_onSignal("log", ({ hostId, payload }) => from(hostId, (mac) => bb.log.error(`${mac.name}: ${payload.message}`)));
    this.host.experimental_onSignal("drop", ({ hostId, payload }) => from(hostId, (mac) => mac.asks.get(payload.id)?.stop.abort()));
    this.host.experimental_onSignal("ask", ({ hostId, payload }) => from(hostId, (mac) => void this.ask(mac, payload)));
    this.host.experimental_onWorkerExit(({ hostId }) => from(hostId, (mac) => void this.keep(mac)));
    needs.news.follow(() => this.far.forEach((mac) => void this.tell(mac)));
  }

  private address(path: string) {
    return new URL(`/api/v1/plugins/${encodeURIComponent(this.bb.pluginId)}/http${path}`, this.bb.server.loopbackBaseUrl);
  }
  private async token() {
    return (await this.bb.sdk.plugins.token({ pluginId: this.bb.pluginId })).token;
  }

  // What there is.

  get told(): Told {
    const on = (id: string) => !this.off.has(id);
    const macs: MacState[] = [...this.far.values()].map(({ id, name, now }) => ({ id, name, on: on(id), ...now }));
    if (this.near) macs.unshift({ id: NEAR, name: this.name, on: on(NEAR), ...this.near.now });
    return { macs, problem: macs.length || !this.looked ? null : NOWHERE };
  }
  private wanted(id: string) {
    return this.needs.enabled() && !this.off.has(id);
  }
  private set(mac: Far, now: NativeState) {
    const before = JSON.stringify(mac.now);
    mac.now = now;
    if (JSON.stringify(now) !== before) this.needs.changed();
  }

  async run(signal: AbortSignal) {
    this.off = new Set((await this.bb.storage.kv.get<string[]>(OFF).catch(() => null)) ?? []);
    const near = this.near?.run(signal, () => this.wanted(NEAR));
    while (!signal.aborted) {
      await this.look().catch((error) => this.bb.log.warn(`the machines of bb: ${error instanceof Error ? error.message : String(error)}`));
      await new Promise<void>((done) => {
        const timer = setTimeout(done, LOOK_EVERY);
        signal.addEventListener("abort", () => (clearTimeout(timer), done()), { once: true });
      });
    }
    for (const mac of this.far.values()) for (const { stop } of mac.asks.values()) stop.abort();
    await near;
  }

  /** Looks which Macs are connected, and sees to them. */
  async look() {
    const [hosts, { primaryHostId }] = await Promise.all([this.bb.sdk.hosts.list(), this.bb.sdk.system.config()]);
    const before = JSON.stringify(this.told);
    this.primary = primaryHostId;
    this.name = hosts.find(({ id }) => id === primaryHostId)?.name ?? this.name;
    const there = hosts.filter(({ id, os, status }) => id !== primaryHostId && os?.family === "macos" && status === "connected");
    for (const id of this.far.keys()) if (!there.some((host) => host.id === id)) this.forget(id);
    for (const { id, name, os } of there) {
      const mac = this.far.get(id) ?? { id, name, now: OUT, pages: "", keeping: false, telling: "no", asks: new Map() };
      mac.name = name;
      this.far.set(id, mac);
      if (Number.parseInt(os?.version ?? "") < MACOS) mac.now = { ...OUT, state: "waiting", problem: OLD };
      else if (this.wanted(id)) void this.keep(mac);
    }
    this.looked = true;
    const others = hosts.filter(({ id, status }) => id !== primaryHostId && status === "connected").map(({ id }) => id).sort().join();
    if (others !== this.others) this.needs.moved();
    this.others = others;
    if (JSON.stringify(this.told) !== before) this.needs.changed();
  }
  private forget(id: string) {
    for (const { stop } of this.far.get(id)?.asks.values() ?? []) stop.abort();
    this.far.delete(id);
  }

  /** Has Psst run on a Mac, and lets it know that the server is there. */
  private async keep(mac: Far) {
    if (mac.keeping) return;
    mac.keeping = true;
    try {
      if (!this.sources) {
        const files = await readSources(ownSources());
        this.sources = { print: printOf(files), files };
      }
      const { print, files } = this.sources, to = { hostId: mac.id }, { revision } = this.needs.news;
      let got = await this.host.call("keep", { print, files: null, revision }, to);
      // It may have been switched off in the meantime.
      if (!this.wanted(mac.id)) return;
      if (got.needs) got = await this.host.call("keep", { print, files, revision }, { ...to, timeoutMs: 120_000 });
      mac.pages = got.pages;
      if (this.wanted(mac.id)) this.set(mac, got.now);
    } catch (error) {
      // Often it has just gone to sleep. The next look tells.
      this.bb.log.debug(`${mac.name}: ${error instanceof Error ? error.message : String(error)}`);
    } finally {
      mac.keeping = false;
    }
  }

  // What the user does.

  /** The one somebody means: by its name, or where they are, or the only one. */
  private find(name: string | null, hostId: string | null): MacState {
    const { macs, problem } = this.told;
    if (name !== null) {
      const found = macs.filter((mac) => mac.id === name || mac.name.toLowerCase() === name.toLowerCase());
      if (found.length === 1) return found[0]!;
      throw new Error(`There is no Mac called “${name}”. There is: ${macs.map((mac) => mac.name).join(", ") || "none"}`);
    }
    const id = hostId === this.primary ? NEAR : hostId, running = macs.filter((mac) => mac.state === "running");
    const mac = running.find((mac) => mac.id === id) ?? running[0] ?? macs.find((mac) => mac.id === id) ?? macs[0];
    if (!mac) throw new Error(problem ?? "bb is still looking for its machines. Try again in a moment.");
    return mac;
  }

  /** Whether the window has heard it. */
  async command(command: HelperCommand, name: string | null, hostId: string | null) {
    const { id } = this.find(name, hostId), { news } = this.needs;
    if (id === NEAR && this.near) return news.command(command);
    return (await this.host.call("tell", { revision: news.revision, command }, { hostId: id })).heard;
  }

  /** `name`: only there. */
  async control(action: "restart" | "rebuild", name: string | null = null) {
    const ids = name === null ? this.told.macs.map(({ id }) => id) : [this.find(name, null).id];
    // Whoever asks for one of them wants it.
    if (name !== null) await this.turn(ids[0]!, true);
    await Promise.all(ids.filter((id) => this.wanted(id)).map((id) => this.restart(id, action)));
  }
  async restart(id: string, action: "start" | "restart" | "rebuild" = "restart") {
    if (id === NEAR && this.near) return this.near.order(action);
    const mac = this.far.get(id);
    if (!mac) return;
    await this.keep(mac);
    this.set(mac, (await this.host.call("control", { action }, { hostId: id })).now);
  }

  /** Switches it on or off, on one Mac. */
  async turn(id: string, on: boolean) {
    if (this.off.has(id) === !on) return;
    if (on) this.off.delete(id);
    else this.off.add(id);
    await this.bb.storage.kv.set(OFF, [...this.off]);
    await this.follow(id);
  }
  /** Does what the setting for all of them says now. Where Psst has given up, it tries again. */
  async switched() {
    await Promise.all(this.told.macs.map(({ id }) => this.follow(id).catch(() => {})));
  }
  private async follow(id: string) {
    const on = this.wanted(id), mac = this.far.get(id);
    try {
      if (id === NEAR && this.near) await this.near.order(on ? "start" : "stop");
      else if (mac && on) await this.restart(id, "start");
      else if (mac) {
        await this.host.call("leave", {}, { hostId: id });
        this.set(mac, OUT);
      }
    } finally {
      this.needs.changed();
    }
  }
  idOf(name: string) {
    return this.find(name, null).id;
  }

  // What goes back and forth.

  private async tell(mac: Far) {
    if (mac.now.state !== "running") return;
    if (mac.telling !== "no") return void (mac.telling = "again");
    do {
      mac.telling = "now";
      await this.host.call("tell", { revision: this.needs.news.revision, command: null }, { hostId: mac.id }).catch(() => {});
    } while ((mac.telling as Far["telling"]) === "again");
    mac.telling = "no";
  }

  /** The app there wants what the one here gets from http.ts, and gets it from there, too. */
  private async ask(mac: Far, { id, method, url, type, page, ...piece }: Ask) {
    const asked = mac.asks.get(id) ?? { pieces: new Pieces(), stop: new AbortController() };
    mac.asks.set(id, asked);
    const body = asked.pieces.add(piece), { signal } = asked.stop;
    if (!body) return;
    let status = 502, sort = "application/json", bytes: Uint8Array = Buffer.from('{"error":"bb did not answer"}');
    try {
      if (!page && !isRoute(url)) throw new Error("Not a route of Psst");
      const response = page
        ? await fetch(pageAddress(url, this.bb.server.loopbackBaseUrl), { signal })
        : await fetch(this.address(url), {
            method,
            signal,
            headers: { "x-bb-plugin-token": await this.token(), "x-psst-mac": mac.id, "x-psst-pages": mac.pages, ...(type ? { "content-type": type } : {}) },
            ...(method === "POST" ? { body: new Uint8Array(body) } : {}),
          });
      bytes = new Uint8Array(await response.arrayBuffer());
      [status, sort] = [response.status, response.headers.get("content-type") ?? "application/octet-stream"];
    } catch {}
    const parts = cut(bytes);
    try {
      for (const [at, body] of parts.entries()) {
        if (signal.aborted) break;
        await this.host.call("answer", { id, status, type: sort, at, of: parts.length, body }, { hostId: mac.id });
      }
    } catch {
    } finally {
      mac.asks.delete(id);
    }
  }

  /** A picture from the log of a session on another machine. */
  async seen(hostId: string, session: string, path: string, at: number): Promise<Seen | null> {
    const found = await this.host.call("seen", { session, path, at }, { hostId });
    return found && { bytes: Buffer.from(found.data, "base64"), mimeType: found.mimeType };
  }
}

/** The app on another Mac may ask what http.ts answers, and nothing else of bb: “/../threads” would lead to all of it. */
const isRoute = (url: string) => /^\/[a-z]+(\?|$)/.test(url);

/** Pages may read what bb shows of the folder of a thread, and nothing else of bb. */
export function pageAddress(url: string, base: string) {
  const address = new URL(url, base);
  if (address.origin !== new URL(base).origin || !/^\/api\/v1\/(environments\/[^/]+|threads\/[^/]+\/thread-storage)\/files\/./.test(address.pathname)) throw new Error("Not a file of a page");
  return address;
}
