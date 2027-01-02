import { definePluginApp, experimental_useCanOpenFileExternally as useCanOpenFile, useBbNavigate, useRealtime, useRealtimeConnectionState, useRpc, useSdk } from "@get-bb/plugin-sdk/app";
import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from "react";
import { toast } from "sonner";
import { type Choice, type Macs, macs, type MacState, NATIVE, nativeAgain, nativeChoose, nativeStatus, nativeTurn } from "./lib/native-status.ts";
import { nextThread } from "./lib/next.ts";
import { GO, going } from "./lib/open.ts";

const contract = { status: nativeStatus, again: nativeAgain, turn: nativeTurn, choose: nativeChoose };

/** How Psst.app is doing on the Macs, for as long as somebody looks. */
function useNative() {
  const rpc = useRpc<typeof contract>(), connection = useRealtimeConnectionState(), navigate = useBbNavigate();
  const [now, setNow] = useState<Macs | null>(null);
  useRealtime(NATIVE, (news) => setNow(macs.parse(news)));
  // News told while the connection was away is lost.
  useEffect(() => {
    if (connection === "connected") void rpc.call("status", {}).then(setNow, () => {});
  }, [connection, rpc]);
  const again = useCallback((id: string) => void rpc.call("again", { id }).catch(() => {}), [rpc]);
  const turn = useCallback((id: string, on: boolean) => void rpc.call("turn", { id, on }).catch(() => toast.error("bb did not answer. Try again.", { id: "psst-turn" })), [rpc]);
  const choose = useCallback((ids: string[]) => void rpc.call("choose", { ids }).catch(() => toast.error("bb did not answer. Try again.", { id: "psst-choose" })), [rpc]);
  const openMachines = useCallback(() => navigate.experimental_toSettings({ section: "machines" }), [navigate]);
  return { now, again, turn, choose, openMachines };
}
type Native = ReturnType<typeof useNative>;

/** Psst wants a page of bb that is no thread. bb follows the links of a plugin by itself, in the window that is looked at. */
function Ways() {
  const link = useRef<HTMLAnchorElement>(null);
  useRealtime(GO, (told) => {
    const way = going.safeParse(told);
    if (!way.success || document.hidden || !link.current) return;
    link.current.href = way.data.href;
    link.current.click();
  });
  return <a ref={link} hidden />;
}

function News() {
  const { now, again, turn, choose, openMachines } = useNative();
  useEffect(() => {
    if (!now?.needsMac) return;
    const id = toast.info("Connect a Mac to run Psst", {
      id: "psst-connect",
      description: "Choose “Add a machine” and run the command in Terminal on your Mac. Psst will start automatically.",
      action: { label: "Open Machines", onClick: openMachines },
      duration: 15000,
    });
    return () => void toast.dismiss(id);
  }, [now?.needsMac, openMachines]);
  return (
    <>
      <Ways />
      {now?.ask && <Question ask={now.ask} {...{ choose, openMachines }} />}
      {now?.macs.map((mac) => <NewsOf key={mac.id} {...{ mac, again, turn }} several={now.macs.length > 1} />)}
    </>
  );
}

/** Of several Macs the user says which are to have Psst. Until then it is on none. */
function Question({ ask, choose, openMachines }: { ask: Choice[] } & Pick<Native, "choose" | "openMachines">) {
  const [here, finders] = useHere(ask), onPage = useSyncExternalStore(page.follow, () => page.asks);
  const [later, setLater] = useState(false);
  useEffect(() => {
    if (onPage || later) return void toast.dismiss(QUESTION);
    toast.custom(() => (
      <div className="w-[356px] max-w-full rounded-lg border border-border bg-popover p-4 text-popover-foreground shadow-lg">
        <Chooser {...{ ask, here, choose, openMachines }} later={() => setLater(true)} />
      </div>
    ), { id: QUESTION, duration: Infinity, dismissible: false });
  }, [ask, here, choose, openMachines, onPage, later]);
  useEffect(() => () => void toast.dismiss(QUESTION), []);
  return finders;
}
const QUESTION = "psst-where";
/** The page of the plugin asks the same, and once is enough. */
const page = {
  asks: false,
  heard: new Set<() => void>(),
  follow: (hear: () => void) => (page.heard.add(hear), () => void page.heard.delete(hear)),
  set(asks: boolean) {
    page.asks = asks;
    page.heard.forEach((hear) => hear());
  },
};

/**
 * The machine this window is on, and what has to be drawn to find it. The helper of bb that runs there says whose it is, to bb's
 * own window as well. It is asked only if bb can reach it already, that is, if it can open files with an app: otherwise the
 * browser might ask the user for access to the local network.
 */
function useHere(ask: Choice[]) {
  const sdk = useSdk();
  const [able, setAble] = useState<Record<string, boolean>>({});
  const [helper, setHelper] = useState<string[]>([]);
  const reached = ask.some(({ hostId }) => able[hostId]);
  useEffect(() => {
    if (reached) void helpers(sdk).then(setHelper, () => {});
  }, [sdk, reached]);
  const finders = ask.map(({ hostId }) => <Finder key={hostId} hostId={hostId} told={setAble} />);
  return [ask.find(({ hostId }) => helper.includes(hostId))?.hostId ?? null, finders] as const;
}
/** The machines the helpers on this computer stand for. There is one for each bb it belongs to. */
async function helpers(sdk: ReturnType<typeof useSdk>): Promise<string[]> {
  const { hostDaemonPort, localHelperPorts }: { hostDaemonPort: number | null; localHelperPorts?: number[] } = await sdk.system.config();
  const ports = localHelperPorts ?? (hostDaemonPort ? [hostDaemonPort] : []);
  const told = await Promise.all(ports.map((port) => fetch(`http://127.0.0.1:${port}/status`, { signal: AbortSignal.timeout(2000) }).then((answer) => answer.json(), () => null).catch(() => null)));
  return told.flatMap((one: { hostId?: unknown } | null) => (typeof one?.hostId === "string" ? [one.hostId] : []));
}
function Finder({ hostId, told }: { hostId: string; told: (change: (able: Record<string, boolean>) => Record<string, boolean>) => void }) {
  const able = useCanOpenFile({ kind: "host", hostId, path: "/etc/hosts" });
  useEffect(() => told((before) => ({ ...before, [hostId]: able })), [hostId, able, told]);
  return null;
}

function MissingMac({ openMachines }: Pick<Native, "openMachines">) {
  return (
    <div className="text-sm text-muted-foreground">
      Don’t see your Mac?{" "}
      <button type="button" className="text-foreground underline underline-offset-2" onClick={openMachines}>Open Machines</button>
    </div>
  );
}

function Chooser({ ask, here, choose, openMachines, later }: { ask: Choice[]; here: string | null; later?: () => void } & Pick<Native, "choose" | "openMachines">) {
  /** Until the user has touched it, the Mac they sit at. */
  const [picked, setPicked] = useState<string[] | null>(null);
  const [sent, setSent] = useState(false);
  const chosen = picked ?? ask.filter(({ hostId }) => hostId === here).map(({ id }) => id);
  const button = "rounded-md px-3 py-1.5 text-sm";
  return (
    <div className="flex flex-col gap-3 text-sm">
      <div>
        <div className="font-medium">Which Macs get Psst?</div>
        <div className="text-muted-foreground">Each one builds it in one to three minutes.</div>
      </div>
      <div className="flex flex-col">
        {ask.map(({ id, hostId, name, away }) => {
          const on = chosen.includes(id), note = hostId === here ? "This Mac" : away ? "Not connected now" : null;
          return (
            <label key={id} className="-mx-2 flex cursor-pointer items-center gap-2.5 rounded-md px-2 py-1.5 hover:bg-accent">
              <input type="checkbox" className="size-4 shrink-0" style={{ accentColor: "currentColor" }} checked={on} onChange={() => setPicked(on ? chosen.filter((one) => one !== id) : [...chosen, id])} />
              <span className="min-w-0 flex-1 truncate">{name}</span>
              {note && <span className="shrink-0 text-xs text-muted-foreground">{note}</span>}
            </label>
          );
        })}
      </div>
      <MissingMac openMachines={() => { later?.(); openMachines(); }} />
      <div className="flex items-center justify-end gap-2">
        {later && (
          <button type="button" onClick={later} className={`${button} text-muted-foreground hover:bg-accent`}>
            Later
          </button>
        )}
        <button
          type="button"
          disabled={!chosen.length || sent}
          onClick={() => {
            choose(chosen);
            // If bb does not answer, it can be pressed again.
            setSent(true);
            setTimeout(() => setSent(false), 3000);
          }}
          className={`${button} bg-primary text-primary-foreground disabled:opacity-50`}
        >
          Install
        </button>
      </div>
    </div>
  );
}

/** Building takes minutes, and until it is done nothing on the Mac says that Psst is on its way. */
function NewsOf({ mac, several, again, turn }: { mac: MacState; several: boolean } & Pick<Native, "again" | "turn">) {
  /** What the toast says now. */
  const told = useRef<"building" | "failed" | null>(null);
  const { id: macId, name, state, first, problem } = mac;
  useEffect(() => {
    const id = `psst-native-${macId}`, before = told.current;
    const on = ` on ${name}`;
    if (state === "building") {
      told.current = "building";
      toast.loading(first ? `Psst is being built${on}` : `Psst is being updated${on}`, { id, description: "It takes one to three minutes. You can go on working.", duration: Infinity });
    } else if (state === "failed" && problem) {
      told.current = "failed";
      toast.error(`Psst is not running${on}`, {
        id,
        description: problem,
        duration: Infinity,
        action: { label: "Try again", onClick: () => again(macId) },
        // Not every Mac has to have it.
        ...(several ? { cancel: { label: "Turn off there", onClick: () => turn(macId, false) } } : {}),
      });
    } else {
      told.current = null;
      // Only a build that somebody saw begin is worth a word when it is done.
      if (state === "running" && before === "building") {
        toast.success(first ? `Psst is ready${on}` : `Psst is up to date${on}`, { id, description: first ? "Press Option twice." : undefined, duration: 6000 });
      } else if (before) toast.dismiss(id);
    }
  }, [macId, name, several, state, first, problem, again, turn]);
  // The Mac is gone, and nobody would say how it went on.
  useEffect(() => () => void (told.current && toast.dismiss(`psst-native-${macId}`)), [macId]);
  return null;
}

const NONE: Choice[] = [];
/** Below the settings: the same, for whoever comes to look. */
function Status() {
  const { now, again, turn, choose, openMachines } = useNative();
  const [here, finders] = useHere(now?.ask ?? NONE), asks = !!now?.ask;
  useEffect(() => {
    page.set(asks);
    return () => page.set(false);
  }, [asks]);
  if (!now) return null;
  if (now.ask) return <>{finders}<Chooser {...{ ask: now.ask, here, choose, openMachines }} /></>;
  const button = "shrink-0 rounded-md border border-border px-3 py-1 hover:bg-accent";
  if (now.problem) return (
    <div className="flex flex-col items-start gap-2 text-sm">
      <p className="text-muted-foreground">{now.problem}</p>
      <button type="button" className={button} onClick={openMachines}>Open Machines</button>
    </div>
  );
  return (
    <div className="flex flex-col gap-3 text-sm">
      {now.macs.map(({ id, name, state, problem, on }) => {
        const words = { off: "Switched off", building: "Being built. It takes one to three minutes", running: "Running. Press Option twice", waiting: problem, failed: problem ?? "Not running" }[state];
        return (
          <div key={id} className="flex items-center justify-between gap-4">
            <div className="min-w-0">
              <div className="truncate">{name}</div>
              <div className={state === "failed" ? "text-destructive-text" : "text-muted-foreground"}>{words}</div>
            </div>
            <div className="flex shrink-0 gap-2">
              {state === "failed" && (
                <button type="button" onClick={() => again(id)} className={button}>
                  Try again
                </button>
              )}
              {state === "off" ? (
                <button type="button" onClick={() => turn(id, true)} className={button}>
                  Run
                </button>
              ) : now.macs.length > 1 && on && (
                <button type="button" onClick={() => turn(id, false)} className={button}>
                  Turn off
                </button>
              )}
            </div>
          </div>
        );
      })}
      {now.macs.length > 0 && <MissingMac openMachines={openMachines} />}
    </div>
  );
}

export default definePluginApp((app) => {
  // bb shows the ids on the page of the plugin.
  app.slots.experimental_appOverlay({ id: "build-progress", component: News });
  app.slots.settingsSection({ id: "status", title: "Status", component: Status });

  // ⌥↓ and ⌥↑ inside bb: a round of the active threads.
  /** Steps that are not on screen yet. Whoever presses twice at once means two threads further, not the same one. */
  let ahead: Promise<string | null> | null = null;

  for (const [by, id, title, key] of [
    [1, "next-active-thread", "Psst: next active thread", "ArrowDown"],
    [-1, "previous-active-thread", "Psst: previous active thread", "ArrowUp"],
  ] as const) {
    app.commands.register({
      id,
      title,
      defaultShortcut: { key, alt: true },
      async run({ threadId, sdk, navigate }) {
        const before = ahead;
        const step = (async () => {
          const from = (await before?.catch(() => null)) ?? threadId;
          const next = await sdk.plugins.callRpc({ pluginId: "psst", method: "next", input: { from, by }, outputSchema: nextThread.output });
          if (next.threadId) navigate.toThread(next.threadId);
          else toast("No other active threads", { id: "psst-next" });
          return next.threadId;
        })();
        ahead = step;
        try {
          await step;
        } finally {
          if (ahead === step) ahead = null;
        }
      },
    });
  }
});
