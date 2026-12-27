import { oneLine, type Row, type Step } from "./steps.ts";

type Said = Extract<Row, { kind: "conversation" }>;
/** Another thread that has written into this one, or that bb tells something about. */
export interface Sender {
  /** Null: there is nowhere to go. */
  threadId: string | null;
  /** Empty: whoever knows the threads puts the name in. */
  title: string;
  event: "message" | "done" | "failed" | "stopped" | "needs" | "note";
}
/** Either a message with its sender, or news in one line. Null: there is nothing in it for the user. */
export type Letter = { from: Sender; text: string } | { step: Step } | null;

/** What bb puts before a message from elsewhere, for the agent to know where it came from. */
const ENVELOPE = /^\[bb (?:message from thread:[^\]]+|system)\]\s*/;
const OUTCOMES = { "child-completed": "done", "child-failed": "failed", "child-interrupted": "stopped" } as const;

/** Undefined: the user has written it. */
export function letterOf(row: Said): Letter | undefined {
  if (row.role !== "user" || (row.initiator !== "agent" && row.initiator !== "system")) return undefined;
  const text = row.text.replace(ENVELOPE, "").trim();
  if (row.initiator === "agent") {
    const own = !row.senderThreadId || row.senderThreadId === row.threadId;
    return own ? undefined : { from: { threadId: row.senderThreadId, title: "", event: "message" }, text };
  }
  const line = (icon: string, verb: string, subject = "") => ({ step: { id: row.id, icon, verb: oneLine(verb, 200), subject: oneLine(subject, 200), note: "", pending: false, more: null } });
  const subject = row.systemMessageSubject;
  const kind = row.systemMessageKind;
  // The first paragraph is bb's sentence about it. What follows is the report of a thread, or advice for the agent.
  const [head = "", ...rest] = text.split("\n\n");
  if (subject?.kind === "thread") {
    const { threadId, threadName: title } = subject;
    const about = head.replace(`@thread:${threadId}`, "").trim();
    if (kind === "child-needs-attention") return { from: { threadId, title, event: "needs" }, text: about.split("\n").slice(1).join("\n").trim() };
    if (kind in OUTCOMES) {
      const event = OUTCOMES[kind as keyof typeof OUTCOMES];
      // The event says that much by itself.
      const why = about.replace(/^(failed|was interrupted)[:.]?\s*/, "");
      return { from: { threadId, title, event }, text: event === "done" ? rest.join("\n\n") : why.slice(0, 1).toUpperCase() + why.slice(1) };
    }
    return line("Info", head.replace(`@thread:${threadId}`, title));
  }
  if (subject?.kind === "thread-batch" && kind === "child-outcome-batch") {
    const all = (subject.outcomes ?? []).map(({ status }) => status);
    const event = all.includes("failed") ? "failed" : all.includes("interrupted") ? "stopped" : "done";
    return { from: { threadId: null, title: `${subject.count} threads`, event }, text: rest[0] ?? "" };
  }
  if (subject?.kind === "directory") return line("Folder", "Moved to", subject.path);
  if (subject?.kind === "tool-call") return subject.suppress ? null : line("Toolbox", "Got the result of", subject.toolName);
  return line("Info", head);
}
