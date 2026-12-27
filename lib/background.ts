import { oneLine, type Timeline } from "./steps.ts";

/** Something that goes on in a thread beside its agent, and often long after the agent has finished its turn. */
export interface Background {
  /** What bb stops it by. */
  id: string;
  title: string;
  startedAt: number;
  stoppable: boolean;
}

/** The watchers, commands, helpers and workflows that are still going on, the oldest first. */
export function inBackground(timeline: Timeline): Background[] {
  if (!("activeBackgroundCommands" in timeline)) return [];
  return [...(timeline.activeWorkflows ?? []), ...(timeline.activeBackgroundCommands ?? [])]
    .map(({ itemId, presentation, workflowName, description, startedAt, stoppable }) => ({
      id: itemId,
      title: oneLine(presentation?.title || workflowName || description, 200),
      startedAt,
      stoppable,
    }))
    .sort((a, b) => a.startedAt - b.startedAt);
}
