/** What an agent may do by itself, from the least to the most. The names are those of bb. */
export const MODES = ["accept-edits", "auto", "full"] as const;
export type Mode = (typeof MODES)[number];

/** The ones a thread can have: those its agent knows, up to the limit of the machine. The same that bb's composer offers. */
export function modesOf(known: readonly string[], limit: Mode = "full"): Mode[] {
  const all = MODES.filter((mode) => known.includes(mode));
  const within = all.filter((mode) => MODES.indexOf(mode) <= MODES.indexOf(limit));
  return within.length ? within : all;
}
