import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";

/** How much of its limits the account in use has spent. */
export interface Limits {
  provider: "claude" | "codex";
  windows: {
    /** "5h", "7d" */
    label: string;
    /** From 0 to 1. */
    used: number;
    /** Epoch milliseconds, null: unknown. */
    resetsAt: number | null;
  }[];
}

const POOL = "account-pool";
const account = z.object({
  provider: z.string(),
  enabled: z.boolean(),
  /** New conversations start on it. */
  active: z.boolean(),
  lastUsedAt: z.number().nullish(),
  limitWindows: z.array(
    z.object({ windowMinutes: z.number().positive().nullish(), utilization: z.number().nullish(), resetAt: z.number().nullish() }),
  ),
});
const pool = z.object({ routing: z.record(z.string(), z.boolean()), accounts: z.array(account) });
export type Pool = z.infer<typeof pool>;

/** One account of each provider, the one new threads run on. Several may take turns; then it is the last one used. */
export function limitsOf({ routing, accounts }: Pool, now = Date.now()): Limits[] {
  return (["claude", "codex"] as const).flatMap((provider) => {
    const [used] = accounts
      .filter((one) => routing[provider] && one.provider === provider && one.enabled && one.active)
      .sort((a, b) => (b.lastUsedAt ?? 0) - (a.lastUsedAt ?? 0));
    const windows = (used?.limitWindows ?? [])
      .flatMap(({ windowMinutes: minutes, utilization, resetAt }) => (minutes && utilization != null ? [{ minutes, utilization, resetAt: resetAt ?? null }] : []))
      .sort((a, b) => a.minutes - b.minutes)
      .map(({ minutes, utilization, resetAt }) => {
        // Nobody has asked since then, but the window has started anew.
        const over = resetAt !== null && resetAt <= now;
        return {
          label: minutes < 1440 ? `${Math.round(minutes / 60)}h` : `${Math.round(minutes / 1440)}d`,
          used: over ? 0 : Math.round(Math.min(1, Math.max(0, utilization)) * 100) / 100,
          resetsAt: over ? null : resetAt,
        };
      });
    return windows.length ? [{ provider, windows }] : [];
  });
}

/**
 * The limits of the accounts in bb's Account Pooler. It writes them down as the agents work, so asking it costs the
 * providers nothing. Only its command tells which account is in use; the request is the one `bb pool status` makes.
 */
export class Usage {
  limits: Limits[] = [];
  private readonly bb: BbPluginApi;
  private readonly onChange: () => void;

  constructor(bb: BbPluginApi, onChange: () => void) {
    this.bb = bb;
    this.onChange = onChange;
  }

  async refresh() {
    // No answer for once is no news.
    const next = await this.read().catch(() => this.limits);
    if (JSON.stringify(next) === JSON.stringify(this.limits)) return;
    this.limits = next;
    this.onChange();
  }

  /** Nothing at all when there is no pooler, or it is turned off. */
  private async read(): Promise<Limits[]> {
    const response = await fetch(new URL(`/api/v1/plugins/${POOL}/cli`, this.bb.server.loopbackBaseUrl), {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ argv: ["status", "--json"], cwd: "/" }),
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) return [];
    const { exitCode, stdout } = z.object({ exitCode: z.number(), stdout: z.string() }).parse(await response.json());
    return exitCode === 0 ? limitsOf(pool.parse(JSON.parse(stdout))) : [];
  }
}
