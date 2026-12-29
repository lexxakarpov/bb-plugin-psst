import { type BbPluginApi, defineRpcContract } from "@get-bb/plugin-sdk";
import { standsAlone } from "bb-plugin-quiet-sidebar/core";
import { Usage } from "bb-plugin-quiet-sidebar/usage";
import { registerHttp } from "./lib/http.ts";
import { NativeService } from "./lib/native-service.ts";
import { NATIVE, nativeAgain, nativeStatus } from "./lib/native-status.ts";
import { nextThread } from "./lib/next.ts";
import { type HelperCommand, Revisions } from "./lib/revisions.ts";
import { Router } from "./lib/router.ts";
import { defineSettings } from "./lib/settings.ts";
import { State } from "./lib/state.ts";
import { Tour } from "./lib/tour.ts";
import { Speech } from "./lib/voice.ts";

const COMMANDS = {
  status: "Show the helper, connection and last error",
  start: "Turn the island on",
  stop: "Turn the island off",
  restart: "Relaunch the helper",
  rebuild: "Recompile the helper and relaunch it",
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
const USAGE = "Usage: bb psst " + Object.keys(COMMANDS).join("|") + " [--json]";

export default async function psst(bb: BbPluginApi) {
  const handle = defineSettings(bb);
  let settings = await handle.get();
  let lastSeen: number | null = null;
  const revisions = new Revisions();
  const state = new State(bb, () => revisions.bump(), () => settings.allAlerts);
  const native = new NativeService(bb, () => bb.realtime.publish(NATIVE, native.state));
  const speech = new Speech(bb);
  const usage = new Usage(bb, () => revisions.bump());
  const tour = new Tour();

  const router = new Router(bb, {
    catalog: () => state.catalog(settings),
    threads: () => state.threads.filter(standsAlone),
    chain: () => settings.router,
    personalProject: () => state.projects.find((project) => project.personal)?.id ?? null,
  });

  state.listen();
  router.listen();
  handle.onChange((next, previous) => {
    settings = next;
    revisions.bump();
    if (next.enabled !== previous.enabled) void native.control(next.enabled ? "start" : "stop").catch(() => {});
  });
  registerHttp(bb, {
    state,
    revisions,
    router,
    speech,
    usage,
    settings: () => settings,
    save: (change) => handle.experimental_set(change),
    seen: () => (lastSeen = Date.now()),
  });

  bb.rpc.register(defineRpcContract({ next: nextThread, status: nativeStatus, again: nativeAgain }), {
    next: ({ from, by }) => ({ threadId: tour.step(state.threads.filter(standsAlone), from, by) }),
    status: () => native.state,
    again: async () => {
      if (!settings.enabled) await handle.experimental_set({ enabled: true });
      void native.control("restart").catch(() => {});
      return {};
    },
  });

  const refresh = (catalog = false) => speech.refresh().then(() => state.refresh(catalog));

  bb.background.service("island", {
    async start(signal) {
      revisions.open();
      let next: NodeJS.Timeout | undefined;
      let wait = RETRY_FIRST;
      const look = async (catalog = false) => {
        await Promise.all([refresh(catalog), usage.refresh()]);
        wait = state.complete && speech.service ? LOOK_EVERY : Math.min(wait * 2, LOOK_EVERY);
        if (!signal.aborted) next = setTimeout(() => void look(), wait);
      };
      try {
        const ready = look(true).then(() => router.start());
        await Promise.all([ready, native.run(signal, () => settings.enabled)]);
        if (!signal.aborted) await new Promise((done) => signal.addEventListener("abort", done, { once: true }));
      } finally {
        clearTimeout(next);
        state.stop();
        revisions.close();
        await router.stop();
      }
    },
  });
  bb.onDispose(() => {
    state.stop();
    revisions.close();
  });

  const status = () => ({
    enabled: settings.enabled,
    pid: native.pid,
    building: native.building,
    connected: revisions.connected > 0,
    lastSeen,
    projects: state.projects.length,
    models: state.models.length,
    threads: state.threads.length,
    /** Who turns a dictation into text; null: bb has none. */
    voice: speech.service,
    lastError: native.lastError ?? state.lastError ?? speech.lastError,
  });

  bb.cli.register({
    name: "psst",
    summary: "Psst, the bb interface in the Mac's notch",
    commands: Object.entries(COMMANDS).map(([name, summary]) => ({
      name,
      summary,
      usage: `bb psst ${name}${name === "say" ? " <text> [--send]" : name === "route" ? " <text>" : ""}`,
    })),
    async run(argv) {
      const [name = "status", ...rest] = argv;
      const json = rest.includes("--json");
      const args = rest.filter((arg) => arg !== "--json");
      const fail = (message: string) => ({ exitCode: 1, stderr: message });
      if (!Object.hasOwn(COMMANDS, name)) return fail(USAGE);
      const send = (command: HelperCommand) =>
        revisions.command(command)
          ? { exitCode: 0, stdout: json ? '{"ok":true}' : "ok" }
          : fail("Psst is not connected. Run: bb psst status");
      try {
        switch (name) {
          case "open":
          case "close":
          case "toggle":
          case "listen":
            return send({ action: name });
          case "say": {
            const text = args.filter((arg) => arg !== "--send").join(" ").trim();
            if (!text || text.length > 8000) return fail("Usage: bb psst say <text> [--send]");
            return send({ action: "say", text, send: args.includes("--send") });
          }
          case "route": {
            const text = args.join(" ").trim();
            if (!text || text.length > 8000) return fail("Usage: bb psst route <text>");
            const started = Date.now();
            const { value: route, by, reason } = await router.route(text);
            if (!route) return fail(reason ?? "No answer");
            const threads = route.action === "open" ? ((await router.find(text, route)).value ?? []) : [];
            const project = state.projects.find((candidate) => candidate.id === route.projectId)?.name ?? null;
            const answer = { project, newProject: route.newProject, model: route.model, effort: route.effort, action: route.action, screens: route.screens, threads: threads.map((id) => state.threads.find((thread) => thread.id === id)).map((thread) => `${thread?.title} (${thread?.projectName})`), by, ms: Date.now() - started };
            return { exitCode: 0, stdout: JSON.stringify(answer, null, json ? 0 : 2) };
          }
          case "start":
          case "stop":
            await handle.experimental_set({ enabled: name === "start" });
            await native.control(name);
            break;
          case "restart":
          case "rebuild":
            if (!settings.enabled) await handle.experimental_set({ enabled: true });
            await native.control(name);
        }
      } catch (error) {
        return fail(error instanceof Error ? error.message : String(error));
      }
      const now = status();
      if (json) return { exitCode: 0, stdout: JSON.stringify(now) };
      const helper = now.building ? "building, one to three minutes" : now.pid ? `running (PID ${now.pid})` : "stopped";
      return {
        exitCode: 0,
        stdout:
          `Psst: ${helper}, ${now.connected ? "connected" : "not connected"}\n` +
          `${now.projects} projects, ${now.models} models, ${now.threads} threads\n` +
          `Dictation: ${now.voice ? `${now.voice}, as in bb` : "off, bb has no voice service"}` +
          (now.lastError ? `\nLast error: ${now.lastError}` : ""),
      };
    },
  });
}
