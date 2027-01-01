import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { type Changes, changesOf, type Pull, type PullAct, pullActs, pullCall, pullsOf, type Result, resultSources, type Shown } from "bb-plugin-quiet-input/core";
import { z } from "zod";

/** What has come of a thread in its project: the files that have changed there, and its pull request. */
export interface Results {
  changes: Changes | null;
  pulls: Pull[];
}
const id = z.string().min(1).max(200);
export const resultsQuery = z.strictObject({
  id,
  /** GitHub is asked anew. */
  fresh: z.literal("1").optional(),
});
export const pullAction = z.strictObject({ environmentId: id, act: z.enum(Object.keys(pullActs) as [PullAct, ...PullAct[]]) });

type Bb = Pick<BbPluginApi, "sdk">;
const rows = z.record(z.string(), z.unknown());
/** The plugins of bb for Git and for GitHub are asked with a list of environments. */
const ask = (bb: Bb, one: Result, keys: string[]) => bb.sdk.plugins.callRpc({ pluginId: resultSources[one].pluginId, method: resultSources[one].method, input: { keys }, outputSchema: rows });

/** So long what GitHub has said is good, and so long if it had no pull request. It is as long in bb. */
const [PULL_MS, NONE_MS] = [30_000, 5 * 60_000];

export class Outcomes {
  private readonly bb: Bb;
  private readonly pulls = new Map<string, { at: number; row: unknown }>();
  private readonly shows: () => Shown;
  constructor(bb: Bb, shows: () => Shown) {
    this.bb = bb;
    this.shows = shows;
  }

  async read(threadId: string, fresh = false): Promise<Results> {
    const wants = this.shows();
    if (!wants.changes && !wants.pull) return { changes: null, pulls: [] };
    const thread = await this.bb.sdk.threads.get({ threadId });
    const own = thread.environmentId;
    // The changes of a thread that works in several copies of its project are in bb alone.
    const [status, pulls] = await Promise.all([own && wants.changes ? ask(this.bb, "changes", [own]) : null, wants.pull ? this.pullsIn(own ? [own] : thread.workEnvironmentIds, fresh) : {}]);
    return { changes: changesOf(status?.[own!]), pulls: pullsOf(pulls) };
  }
  private async pullsIn(places: readonly string[], fresh: boolean) {
    const isOld = (place: string) => {
      const known = this.pulls.get(place);
      return fresh || !known || Date.now() - known.at > ((known.row as { outcome?: string }).outcome === "absent" ? NONE_MS : PULL_MS);
    };
    const old = places.filter(isOld);
    // Without GitHub there is still what it has said last.
    const said = old.length ? await ask(this.bb, "pull", old).catch(() => ({})) : {};
    for (const [place, row] of Object.entries(said)) this.pulls.set(place, { at: Date.now(), row });
    return Object.fromEntries(places.flatMap((place) => (this.pulls.has(place) ? [[place, this.pulls.get(place)!.row]] : [])));
  }

  async act({ act, environmentId }: z.infer<typeof pullAction>) {
    await this.bb.sdk.plugins.callRpc({ pluginId: resultSources.pull.pluginId, ...pullCall(act, environmentId), outputSchema: z.unknown() });
    this.pulls.delete(environmentId);
  }
}

const patchOf = z.object({ patch: z.object({ patch: z.string(), truncated: z.boolean().optional() }) });
/** What is new in one file, as Git tells it. Null: nothing that could be read as text, or all of it is new. */
export async function readPatch(bb: Bb, threadId: string, path: string): Promise<{ text: string; whole: boolean } | null> {
  const { environmentId } = await bb.sdk.threads.get({ threadId });
  if (!environmentId) return null;
  const changes = changesOf((await ask(bb, "changes", [environmentId]))[environmentId]);
  if (!changes?.files.some((file) => file.path === path)) return null;
  const target = changes.base ? { type: "branch_committed", mergeBaseBranch: changes.base } : { type: "uncommitted" };
  // The names of these rows are bb's own: what is asked for, in a list.
  const key = JSON.stringify([environmentId, target, false, path, "current"]);
  const said = patchOf.safeParse((await bb.sdk.plugins.callRpc({ pluginId: resultSources.changes.pluginId, method: "patches", input: { keys: [key] }, outputSchema: rows }))[key]);
  const text = said.success && hunksOf(said.data.patch.patch);
  return text ? { text, whole: !said.data.patch.truncated } : null;
}
/** A patch for reading: without what Git says of the file, and with the number of the first line before each part of it. */
export function hunksOf(patch: string): string | null {
  const start = patch.search(/^@@ /m);
  if (start < 0 || /^new file mode /m.test(patch.slice(0, start))) return null;
  return patch
    .slice(start)
    .replace(/\r/g, "")
    .replace(/^\\ .*\n?/gm, "")
    .replace(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@ ?(.*)$/gm, (_, line: string, about: string) => `⋯ ${line}${about && `  ${about}`}`)
    .replace(/^⋯ [01]\n/, "")
    .trimEnd();
}
