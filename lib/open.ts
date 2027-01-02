import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";

/** The signal for the windows of bb: a page of bb that is no thread. They follow a link there (app.tsx). */
export const GO = "go";
export const going = z.object({ href: z.string().startsWith("/plugins/") });

interface Shown {
  /** In how many windows of bb it has been opened. None: bb is not open anywhere, or has only just been started. */
  delivered: number;
  /** Where a browser finds the same, for a Mac without the app of bb. Null: bb has no address for that Mac. */
  url: string | null;
}
interface What {
  threadId?: string;
  path?: string;
  /** Null: the page with all of them. */
  automation?: { id: string; projectId: string } | null;
}
type Bb = Pick<BbPluginApi, "sdk" | "server"> & { realtime?: BbPluginApi["realtime"] };

const AUTOMATIONS = "/plugins/automations/automations";
const pageOf = ({ threadId, automation }: What) => {
  const parts = threadId !== undefined ? ["/threads", threadId] : automation ? [AUTOMATIONS, automation.projectId, automation.id] : [automation === null ? AUTOMATIONS : "/"];
  return [parts[0], ...parts.slice(1).map((part) => encodeURIComponent(part!))].join("/");
};
/** The address that other machines have for bb. */
const abroad = (bb: Bb) => bb.sdk.system.config().then(({ serverAccess }) => serverAccess.effectiveUrl, () => null);

/** Opens a thread, with a file beside it, or an automation in the windows of bb that are there. `far`: for a Mac that is not the one of bb. */
export async function openInBB(bb: Bb, what: What, far = false): Promise<Shown> {
  const { threadId, path } = what, href = pageOf(what);
  // Nobody tells how many have heard it.
  if (threadId === undefined && what.automation !== undefined) bb.realtime?.publish(GO, { href });
  const [{ delivered }, base] = await Promise.all([
    threadId === undefined
      ? { delivered: what.automation === undefined ? 0 : 1 }
      : bb.sdk.threads.open({ threadId, file: path === undefined ? null : { source: "host", path, lineNumber: null } }),
    far ? abroad(bb) : bb.server.loopbackBaseUrl,
  ]);
  return { delivered, url: base && new URL(href, base).href };
}

/** The address of a thread, for wherever it is pasted: the one that works everywhere, if bb has one. */
export async function linkTo(bb: Bb, threadId: string, far = false) {
  const base = (await abroad(bb)) ?? (far ? null : bb.server.loopbackBaseUrl);
  if (!base) throw new Error("bb has no address for other machines.");
  return new URL(pageOf({ threadId }), base).href;
}
