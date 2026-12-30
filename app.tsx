import { definePluginApp, useRealtime, useRealtimeConnectionState, useRpc } from "@get-bb/plugin-sdk/app";
import { useCallback, useEffect, useRef, useState } from "react";
import { toast } from "sonner";
import { type Macs, macs, type MacState, NATIVE, nativeAgain, nativeStatus, nativeTurn } from "./lib/native-status.ts";
import { nextThread } from "./lib/next.ts";

const contract = { status: nativeStatus, again: nativeAgain, turn: nativeTurn };

/** How Psst.app is doing on the Macs, for as long as somebody looks. */
function useNative() {
  const rpc = useRpc<typeof contract>(), connection = useRealtimeConnectionState();
  const [now, setNow] = useState<Macs | null>(null);
  useRealtime(NATIVE, (news) => setNow(macs.parse(news)));
  // News told while the connection was away is lost.
  useEffect(() => {
    if (connection === "connected") void rpc.call("status", {}).then(setNow, () => {});
  }, [connection, rpc]);
  const again = useCallback((id: string) => void rpc.call("again", { id }).catch(() => {}), [rpc]);
  const turn = useCallback((id: string, on: boolean) => void rpc.call("turn", { id, on }).catch(() => {}), [rpc]);
  return { now, again, turn };
}
type Native = ReturnType<typeof useNative>;

function News() {
  const { now, again, turn } = useNative();
  return now?.macs.map((mac) => <NewsOf key={mac.id} {...{ mac, again, turn }} several={now.macs.length > 1} />);
}

/** Building takes minutes, and until it is done nothing on the Mac says that Psst is on its way. */
function NewsOf({ mac, several, again, turn }: { mac: MacState; several: boolean } & Pick<Native, "again" | "turn">) {
  /** What the toast says now. */
  const told = useRef<"building" | "failed" | null>(null);
  const { id: macId, name, state, first, problem } = mac;
  useEffect(() => {
    const id = `psst-native-${macId}`, before = told.current;
    const on = several ? ` on ${name}` : "", your = several ? name : "your Mac";
    if (state === "building") {
      told.current = "building";
      toast.loading(first ? `Psst is being built for ${your}` : `Psst is being updated${on}`, { id, description: "It takes one to three minutes. You can go on working.", duration: Infinity });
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
        toast.success(first ? `Psst is in the notch of ${your}` : `Psst is up to date${on}`, { id, description: first ? "Press Option twice." : undefined, duration: 6000 });
      } else if (before) toast.dismiss(id);
    }
  }, [macId, name, several, state, first, problem, again, turn]);
  // The Mac is gone, and nobody would say how it went on.
  useEffect(() => () => void (told.current && toast.dismiss(`psst-native-${macId}`)), [macId]);
  return null;
}

/** Below the settings: the same, for whoever comes to look. */
function Status() {
  const { now, again, turn } = useNative();
  if (!now) return null;
  if (now.problem) return <p className="text-sm text-muted-foreground">{now.problem}</p>;
  const button = "shrink-0 rounded-md border border-border px-3 py-1 hover:bg-accent";
  return (
    <div className="flex flex-col gap-3 text-sm">
      {now.macs.map(({ id, name, state, problem, on }) => {
        const words = { off: "Switched off", building: "Being built. It takes one to three minutes", running: "Running. Press Option twice", waiting: problem, failed: problem ?? "Not running" }[state];
        return (
          <div key={id} className="flex items-center justify-between gap-4">
            <div className="min-w-0">
              {now.macs.length > 1 && <div className="truncate">{name}</div>}
              <div className={state === "failed" ? "text-destructive-text" : "text-muted-foreground"}>{words}</div>
            </div>
            <div className="flex shrink-0 gap-2">
              {state === "failed" && (
                <button type="button" onClick={() => again(id)} className={button}>
                  Try again
                </button>
              )}
              {(now.macs.length > 1 || !on) && (
                <button type="button" onClick={() => turn(id, !on)} className={button}>
                  {on ? "Turn off" : "Turn on"}
                </button>
              )}
            </div>
          </div>
        );
      })}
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
