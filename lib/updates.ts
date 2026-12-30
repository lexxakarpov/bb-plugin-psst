import type { BbPluginApi } from "@get-bb/plugin-sdk";

/** A newer version that bb can install here. */
export interface Update {
  version: string;
  /** bb is at it. When it is done, it starts the new version, and this one ends. */
  busy: boolean;
  /** Why the last attempt came to nothing. */
  problem: string | null;
}

const ASK_EVERY = 1_000;
const GIVE_UP_AFTER = 60;
type Plugins = Pick<BbPluginApi["sdk"]["plugins"], "listUpdateResults" | "experimental_startUpdate"> & {
  experimental_updateJobs: Pick<BbPluginApi["sdk"]["plugins"]["experimental_updateJobs"], "get">;
};

/**
 * Tells the window about a new version of Psst. bb looks for one every few hours by itself, and here only its last answer
 * is read. It installs nothing without being told to, and shows what it has found only in its own settings.
 */
export class Updates {
  update: Update | null = null;
  private readonly plugins: Plugins;
  private readonly pluginId: string;
  private readonly changed: () => void;
  private readonly askEvery: number;

  constructor(bb: { pluginId: string; sdk: { plugins: Plugins } }, changed: () => void, askEvery = ASK_EVERY) {
    this.plugins = bb.sdk.plugins;
    this.pluginId = bb.pluginId;
    this.changed = changed;
    this.askEvery = askEvery;
  }

  async refresh() {
    if (this.update?.busy) return;
    // No answer for once is no news.
    const found = await this.plugins.listUpdateResults().catch(() => null);
    if (!found || this.update?.busy) return;
    const own = found.find(({ id }) => id === this.pluginId);
    const version = own?.outcome === "update-available" ? (own.candidate?.version ?? null) : null;
    if (version !== (this.update?.version ?? null)) this.tell(version ? { version, busy: false, problem: null } : null);
  }

  /** Comes back as soon as bb has begun. What becomes of it is told in `update`. */
  async start() {
    if (!this.update) throw new Error("There is no new version.");
    if (this.update.busy) return;
    const { version } = this.update;
    this.tell({ version, busy: true, problem: null });
    try {
      void this.follow(version, (await this.plugins.experimental_startUpdate({ pluginId: this.pluginId, expectedVersion: version })).id);
    } catch (error) {
      this.tell({ version, busy: false, problem: error instanceof Error ? error.message : String(error) });
    }
  }

  private async follow(version: string, jobId: string) {
    for (let silent = 0; silent < GIVE_UP_AFTER; ) {
      await new Promise((resolve) => setTimeout(resolve, this.askEvery));
      const job = await this.plugins.experimental_updateJobs.get({ jobId }).catch(() => null);
      silent = job ? 0 : silent + 1;
      if (job?.state === "failed") return this.tell({ version, busy: false, problem: job.error });
      if (job?.state !== "completed") continue;
      if (job.result.outcome === "rolled-back") return this.tell({ version, busy: false, problem: job.result.detail ?? "The new version did not start, so the old one is back." });
      return this.tell(null);
    }
    this.tell({ version, busy: false, problem: "bb does not say what became of it. Try: bb plugin update " + this.pluginId });
  }

  private tell(update: Update | null) {
    this.update = update;
    this.changed();
  }
}
