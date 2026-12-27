import { definePluginApp } from "@get-bb/plugin-sdk/app";
import { toast } from "sonner";
import { nextThread } from "./lib/next.ts";

export default definePluginApp((app) => {
  // ⌥↓ and ⌥↑ inside bb: the same round of active threads as in the island.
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
