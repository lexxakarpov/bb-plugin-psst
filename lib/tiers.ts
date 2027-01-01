import type { BbPluginApi } from "@get-bb/plugin-sdk";

/** How fast a provider answers, and at what price. The one every thread has if nothing else is said has no entry of its own. */
export interface Tier {
  id: string;
  /** What bb calls it: "Fast". */
  label: string;
  about: string;
}
/** bb's name for the usual speed. */
export const USUAL = "default";

interface Declaring {
  capabilities: { supportsServiceTier?: boolean };
  serviceTiers?: { id: string; label: string; description?: string }[];
}
interface Narrowing {
  supportedServiceTiers?: { id: string; label?: string; description?: string }[];
}

/**
 * What there is to choose from beside the usual speed: what the provider declares, as far as the model has it. A model
 * that says nothing about it has them all. The rules are those of bb's own menu (its `resolveServiceTierOptions`).
 */
export function tiersOf({ capabilities, serviceTiers = [] }: Declaring, model?: Narrowing): Tier[] {
  if (!capabilities.supportsServiceTier) return [];
  const own = model?.supportedServiceTiers;
  return serviceTiers.flatMap(({ id, label, description }) => {
    const its = own?.find((tier) => tier.id === id);
    return id === USUAL || (own && !its) ? [] : [{ id, label: its?.label ?? label, about: its?.description ?? description ?? "" }];
  });
}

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
