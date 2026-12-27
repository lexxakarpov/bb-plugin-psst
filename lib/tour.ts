import type { ThreadInfo } from "./state.ts";

type Stop = Pick<ThreadInfo, "id" | "status">;

/**
 * Where ⌥↓ and ⌥↑ lead, in Psst and in bb alike: round the threads that work, wait for an answer, or have ended
 * unread. A thread that wants nothing any more is left out, also when it was just opened.
 *
 * The list itself is no guide. Its order changes with every event, so the same two threads would come up again and
 * again. The round keeps its order while it is walked.
 */
export class Tour {
  private round: string[] = [];

  /** `threads` with the most pressing first. `from`: the thread on screen. Null: there is nowhere to go. */
  step(threads: Stop[], from: string | null, by: 1 | -1): string | null {
    this.round = this.plan(threads, from);
    const next = this.at(this.round, from, by);
    return next === from ? null : next;
  }

  /** Where a step or two either way would lead, without taking them: the nearest first. */
  around(threads: Stop[], from: string): string[] {
    const round = this.plan(threads, from);
    const ids = [1, -1, 2, -2].flatMap((by) => this.at(round, from, by) ?? []);
    return [...new Set(ids)].filter((id) => id !== from);
  }

  private at(round: string[], from: string | null, by: number): string | null {
    const at = from === null ? -1 : round.indexOf(from);
    return round.at(at < 0 ? (by > 0 ? 0 : -1) : (at + by) % round.length) ?? null;
  }

  private plan(threads: Stop[], from: string | null): string[] {
    const active = threads.filter(({ status }) => status !== "idle").map(({ id }) => id);
    // Someone who came here another way starts a new round, with the most pressing thread next.
    const known = from === null ? [] : this.round.includes(from) ? this.round : [from];
    const kept = known.filter((id) => id === from || active.includes(id));
    return [...kept, ...active.filter((id) => !kept.includes(id))];
  }
}
