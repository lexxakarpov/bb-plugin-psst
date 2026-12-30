import type { BbPluginApi } from "@get-bb/plugin-sdk";

interface Shown {
  /** In how many windows of bb it has been opened. None: bb is not open anywhere, or has only just been started. */
  delivered: number;
  /** Where a browser finds the same, for a Mac without the app of bb. Null: bb has no address for that Mac. */
  url: string | null;
}

/** Opens a thread, with a file beside it, in the windows of bb that are there. `far`: for a Mac that is not the one of bb. */
export async function openInBB(bb: Pick<BbPluginApi, "sdk" | "server">, { threadId, path }: { threadId?: string; path?: string }, far = false): Promise<Shown> {
  const [{ delivered }, base] = await Promise.all([
    threadId === undefined
      ? { delivered: 0 }
      : bb.sdk.threads.open({ threadId, file: path === undefined ? null : { source: "host", path, lineNumber: null } }),
    far ? bb.sdk.system.config().then(({ serverAccess }) => serverAccess.effectiveUrl, () => null) : bb.server.loopbackBaseUrl,
  ]);
  return { delivered, url: base && new URL(threadId === undefined ? "/" : `/threads/${encodeURIComponent(threadId)}`, base).href };
}
