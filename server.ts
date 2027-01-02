import { type BbPluginApi, defineRpcContract } from "@get-bb/plugin-sdk";
import { READERS, Router, Speech } from "bb-plugin-quiet-input/server";
import { Usage } from "bb-plugin-quiet-sidebar/usage";
import { registerHttp } from "./lib/http.ts";
import { Macs, NEAR } from "./lib/macs.ts";
import { type MacState, NATIVE, nativeAgain, nativeChoose, nativeStatus, nativeTurn } from "./lib/native-status.ts";
import { type HelperCommand, News } from "./lib/news.ts";
import { nextThread } from "./lib/next.ts";
import { findThreads, readWords } from "./lib/reading.ts";
import { defineSettings, readersOf } from "./lib/settings.ts";
import { isAlone, State } from "./lib/state.ts";
import { Tour } from "./lib/tour.ts";
import { Updates } from "./lib/updates.ts";

const COMMANDS = {
  status: "Show on which Macs Psst runs, and if not, why",
  start: "Turn Psst on",
  stop: "Turn Psst off",
  restart: "Relaunch the app",
  rebuild: "Compile the app anew and relaunch it",
  open: "Open the window",
  close: "Fold the window into the notch",
  toggle: "Open or fold the window",
  listen: "Open the window and start dictation",
  route: "Show which project, new project, model or existing thread a phrase would select",
  say: "Fill the window as if the text had been dictated; --send really sends it",
} as const;
/** bb has no news for the models, the voice service and the limits, so they are looked up; sooner while something is missing. */
const LOOK_EVERY = 60_000;
const RETRY_FIRST = 1_000;
const USAGE = "Usage: bb psst " + Object.keys(COMMANDS).join("|") + " [--mac <name>] [--json]";

export default async function psst(bb: BbPluginApi) {
  const handle = defineSettings(bb);
  let settings = await handle.get();
  let lastSeen: number | null = null;
  const news = new News();
  const state = new State(bb, () => news.bump(), () => settings.allAlerts);
  const macs = new Macs(bb, { enabled: () => settings.enabled, news, changed: () => bb.realtime.publish(NATIVE, macs.told), moved: () => void state.reload() });
  const speech = new Speech(bb);
  const usage = new Usage(bb, () => news.bump());
  const updates = new Updates(bb, () => news.bump());
  const tour = new Tour();

  const router = new Router(bb, {
    catalog: () => state.choices.catalog(settings.aliases),
    threads: () => state.threads.filter(isAlone),
    chain: () => readersOf(settings),
    personalProject: () => state.choices.personalProject,
  });

  state.listen();
  router.listen();
  handle.onChange((next, previous) => {
    settings = next;
    news.bump();
    if (next.enabled !== previous.enabled) void macs.switched();
    // Without a reader the hidden thread it works in is not needed any more.
    if (!readersOf(next) !== !readersOf(previous)) void (readersOf(next) ? router.start() : router.stop());
  });
  registerHttp(bb, {
    state,
    news,
    router,
    speech,
    usage,
    updates,
    seenElsewhere: (...picture) => macs.seen(...picture),
    settings: () => settings,
    // Switched on with no model left in the list, it begins with the usual ones.
    save: (change) => handle.experimental_set(change.smartReading && !settings.router.trim() ? { ...change, router: READERS } : change),
    // On the only Mac it is the setting itself, which `bb psst start` turns on again. One of several goes alone.
    turnOff: (mac) => (macs.told.macs.length > 1 ? macs.turn(mac ?? NEAR, false) : handle.experimental_set({ enabled: false })),
    seen: () => (lastSeen = Date.now()),
  });

  bb.rpc.register(defineRpcContract({ next: nextThread, status: nativeStatus, again: nativeAgain, turn: nativeTurn, choose: nativeChoose }), {
    next: ({ from, by }) => ({ threadId: tour.step(state.threads.filter(isAlone), from, by) }),
    status: () => macs.told,
    again: async ({ id }) => {
      if (!settings.enabled) await handle.experimental_set({ enabled: true });
      void macs.restart(id).catch(() => {});
      return {};
    },
    turn: async ({ id, on }) => {
      if (on && !settings.enabled) await handle.experimental_set({ enabled: true });
      void macs.turn(id, on).catch(() => {});
      return {};
    },
    choose: async ({ ids }) => {
      await macs.choose(ids);
      return {};
    },
  });

  const refresh = (catalog = false) => speech.refresh().then(() => state.refresh(catalog));

  bb.background.service("mac-app", {
    async start(signal) {
      news.open();
      await Promise.all([macs.load(), state.chosen.load()]);
      let next: NodeJS.Timeout | undefined;
      let wait = RETRY_FIRST;
      const look = async (catalog = false) => {
        await Promise.all([refresh(catalog), usage.refresh(), updates.refresh(), state.refreshAutomations()]);
        wait = state.choices.complete && speech.service ? LOOK_EVERY : Math.min(wait * 2, LOOK_EVERY);
        if (!signal.aborted) next = setTimeout(() => void look(), wait);
      };
      try {
        const ready = look(true).then(() => router.start());
        await Promise.all([ready, macs.run(signal)]);
      } finally {
        clearTimeout(next);
        state.stop();
        news.close();
        await router.stop();
      }
    },
  });
  bb.onDispose(() => {
    state.stop();
    news.close();
  });

  const status = () => ({
    enabled: settings.enabled,
    ...macs.told,
    lastSeen,
    projects: state.choices.projects.length,
    models: state.choices.models.length,
    threads: state.threads.length,
    /** Who turns a dictation into text; null: bb has none. */
    voice: speech.service,
    /** A newer version that bb can install; null: there is none. */
    update: updates.update?.version ?? null,
    lastError: state.lastError ?? speech.lastError,
  });

  bb.cli.register({
    name: "psst",
    summary: "Psst, the bb interface in the Mac's notch",
    commands: Object.entries(COMMANDS).map(([name, summary]) => ({
      name,
      summary,
      usage: `bb psst ${name}${name === "say" ? " <text> [--send]" : name === "route" ? " <text>" : ""}`,
    })),
    async run(argv, { threadId }) {
      const [name = "status", ...rest] = argv;
      // “--mac <name>” may stand anywhere, but not in what is said.
      const at = name === "say" || name === "route" ? -1 : rest.indexOf("--mac");
      const mac = at < 0 ? null : (rest.splice(at, 2)[1] ?? "");
      const json = rest.includes("--json");
      const args = rest.filter((arg) => arg !== "--json");
      const fail = (message: string) => ({ exitCode: 1, stderr: message });
      if (!Object.hasOwn(COMMANDS, name)) return fail(USAGE);
      /** Whoever asks in a thread most likely sits at the machine it works on. */
      const here = async () => {
        const environmentId = threadId && (await bb.sdk.threads.get({ threadId }).catch(() => null))?.environmentId;
        return environmentId ? (await bb.sdk.environments.get({ environmentId }).catch(() => null))?.hostId ?? null : null;
      };
      const send = async (command: HelperCommand) =>
        (await macs.command(command, mac, await here()))
          ? { exitCode: 0, stdout: json ? '{"ok":true}' : "ok" }
          : fail("Psst is not connected. Run: bb psst status");
      try {
        switch (name) {
          case "open":
          case "close":
          case "toggle":
          case "listen":
            return await send({ action: name });
          case "say": {
            const text = args.filter((arg) => arg !== "--send").join(" ").trim();
            if (!text || text.length > 8000) return fail("Usage: bb psst say <text> [--send]");
            return await send({ action: "say", text, send: args.includes("--send") });
          }
          case "route": {
            const text = args.join(" ").trim();
            if (!text || text.length > 8000) return fail("Usage: bb psst route <text>");
            const started = Date.now();
            const { value: route, by, reason } = await readWords(router, text);
            if (!route) return fail(reason ?? "No answer");
            const wanted = route.action === "open" ? [{ words: text, threadWords: route.threadWords, projectId: route.projectId }] : route.mentions.map(({ name, words }) => ({ words, threadWords: name, projectId: null }));
            const threads: string[] = [];
            for (const { words, ...one } of wanted) threads.push(...((await findThreads(router, words, one)).value ?? []));
            const project = state.choices.projects.find((candidate) => candidate.id === route.projectId)?.name ?? null;
            const answer = { project, newProject: route.newProject, model: route.model, effort: route.effort, action: route.action, screens: route.screens, threads: threads.map((id) => state.threads.find((thread) => thread.id === id)).map((thread) => `${thread?.title} (${thread?.projectName})`), by, ms: Date.now() - started };
            return { exitCode: 0, stdout: JSON.stringify(answer, null, json ? 0 : 2) };
          }
          case "start":
          case "stop":
            if (mac !== null) await macs.turn(macs.idOf(mac), name === "start");
            if (mac === null || name === "start") await handle.experimental_set({ enabled: name === "start" });
            if (mac === null) await macs.switched();
            break;
          case "restart":
          case "rebuild":
            if (!settings.enabled) await handle.experimental_set({ enabled: true });
            await macs.control(name, mac);
        }
      } catch (error) {
        return fail(error instanceof Error ? error.message : String(error));
      }
      const now = status();
      if (json) return { exitCode: 0, stdout: JSON.stringify(now) };
      const how = ({ state, pid, problem }: MacState) =>
        ({ building: "building, one to three minutes", running: `running (PID ${pid})`, off: now.ask ? "not chosen yet" : "off", waiting: problem, failed: problem })[state];
      return {
        exitCode: 0,
        stdout:
          (now.macs.map((mac) => `${mac.name}: ${how(mac)}\n`).join("") || (now.ask ? "" : `${now.problem ?? "bb is still looking for its machines"}\n`)) +
          (now.ask ? 'On which Macs do you want Psst? Say it in bb, or here: bb psst start --mac "<name>"\n' : "") +
          `${now.projects} projects, ${now.models} models, ${now.threads} threads\n` +
          `Dictation: ${now.voice ? `${now.voice}, as in bb` : "off, bb has no voice service"}` +
          (now.update ? `\nVersion ${now.update} is there. To install it: bb plugin update psst` : "") +
          (now.lastError ? `\nLast error: ${now.lastError}` : ""),
      };
    },
  });
}
