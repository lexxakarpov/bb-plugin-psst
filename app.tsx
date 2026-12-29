import { definePluginApp, useRealtime, useRealtimeConnectionState, useRpc } from "@get-bb/plugin-sdk/app";
import { useCallback, useEffect, useRef, useState } from "react";
import { toast } from "sonner";
import { NATIVE, nativeAgain, nativeState, type NativeState, nativeStatus } from "./lib/native-status.ts";
import { nextThread } from "./lib/next.ts";

const contract = { status: nativeStatus, again: nativeAgain };

/** How Psst.app is doing, for as long as somebody looks. */
function useNative() {
  const rpc = useRpc<typeof contract>(), connection = useRealtimeConnectionState();
  const [now, setNow] = useState<NativeState | null>(null);
  useRealtime(NATIVE, (news) => setNow(nativeState.parse(news)));
  // News told while the connection was away is lost.
  useEffect(() => {
    if (connection === "connected") void rpc.call("status", {}).then(setNow, () => {});
  }, [connection, rpc]);
  const again = useCallback(() => void rpc.call("again", {}).catch(() => {}), [rpc]);
  return { now, again };
}

/** Building takes minutes, and until it is done nothing on the Mac says that Psst is on its way. */
function News() {
  const { now, again } = useNative();
  /** What the toast says now. */
  const told = useRef<"building" | "failed" | null>(null);
  const { state, first = false, problem } = now ?? {};
  useEffect(() => {
    const id = "psst-native", before = told.current;
    if (state === "building") {
      told.current = "building";
      toast.loading(first ? "Psst is being built for your Mac" : "Psst is being updated", { id, description: "It takes one to three minutes. You can go on working.", duration: Infinity });
    } else if (state === "failed" && problem) {
      told.current = "failed";
      toast.error("Psst is not running", { id, description: problem, duration: Infinity, action: { label: "Try again", onClick: again } });
    } else if (state === "running" || state === "off") {
      told.current = null;
      // Only a build that somebody saw begin is worth a word when it is done.
      if (state === "running" && before === "building") {
        toast.success(first ? "Psst is in the notch of your Mac" : "Psst is up to date", { id, description: first ? "Press Option twice." : undefined, duration: 6000 });
      } else if (before) toast.dismiss(id);
    }
  }, [state, first, problem, again]);
  return null;
}

/** Below the settings: the same, for whoever comes to look. */
function Status() {
  const { now, again } = useNative();
  if (!now) return null;
  const words = { off: "Switched off", building: "Being built. It takes one to three minutes", running: "Running. Press Option twice", failed: now.problem ?? "Not running" }[now.state];
  return (
    <div className="flex items-center justify-between gap-4 text-sm">
      <span className={now.state === "failed" ? "text-destructive-text" : "text-muted-foreground"}>{words}</span>
      {now.state === "failed" && (
        <button type="button" onClick={again} className="shrink-0 rounded-md border border-border px-3 py-1 hover:bg-accent">
          Try again
        </button>
      )}
    </div>
  );
}

export default definePluginApp((app) => {
  app.slots.experimental_appOverlay({ id: "news", component: News });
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
