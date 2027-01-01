import type { BbPluginApi } from "@get-bb/plugin-sdk";

const KEY = "tiers";

/** What was chosen last for new threads, for each provider on its own, as bb's composer keeps it. */
export class Chosen {
  all: Record<string, string> = {};
  private readonly bb: Pick<BbPluginApi, "storage">;
  constructor(bb: Pick<BbPluginApi, "storage">) {
    this.bb = bb;
  }
  async load() {
    this.all = (await this.bb.storage.kv.get<Record<string, string>>(KEY)) ?? {};
  }
  async choose(providerId: string, tier: string) {
    this.all = { ...this.all, [providerId]: tier };
    await this.bb.storage.kv.set(KEY, this.all);
  }
}
