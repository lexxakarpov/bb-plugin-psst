import type { Nodes } from "mdast";
import { fromMarkdown } from "mdast-util-from-markdown";

/** bb writes `@thread:thr_…`, with the number of a message after it or without, and `@project:proj_…`. */
const MENTION = /(?<![\w/@:])@(thread|project):([a-z]+_\w+)(?:#msg=\d+)?/g;
export type NameOf = (kind: "thread" | "project", id: string) => string | null;

export const mentionedThreads = (text: string) => [...text.matchAll(MENTION)].flatMap(([, kind, id]) => (kind === "thread" ? [id!] : []));

/** What bb keeps beside the text of a message for every tag in it, so that it shows the name and leads there. */
export interface Tag {
  start: number;
  end: number;
  resource: { kind: "thread"; threadId: string; projectId?: string; label: string } | { kind: "project"; projectId: string; label: string };
}
/** One that points at a single message has no such entry: bb reads it from the text. */
export const tagsIn = (text: string, resourceOf: (kind: "thread" | "project", id: string) => Tag["resource"] | null): Tag[] =>
  [...text.matchAll(MENTION)].flatMap(({ 0: whole, 1: kind, 2: id, index }) => {
    const resource = whole.includes("#") ? null : resourceOf(kind as "thread" | "project", id!);
    return resource ? [{ start: index, end: index + whole.length, resource }] : [];
  });

/** For a line without markup. What has no name stays as it was written. */
export const plainMentions = (text: string, nameOf: NameOf) =>
  text.replace(MENTION, (whole, kind, id) => nameOf(kind, id) ?? whole);

const escaped = (name: string) => name.replace(/[\\`*_{}[\]<>#&!|~]/g, "\\$&");

/** Threads become links the island opens, projects their names. Code and links are left alone. */
export function linkMentions(text: string, nameOf: NameOf): string {
  if (text.search(MENTION) < 0) return text;
  let result = "";
  let from = 0;
  const visit = (node: Nodes) => {
    if (node.type === "text") {
      const [start, end] = [node.position!.start.offset!, node.position!.end.offset!];
      result += text.slice(from, start);
      result += text.slice(start, end).replace(MENTION, (whole, kind, id) => {
        const name = nameOf(kind, id);
        if (name === null) return whole;
        return kind === "thread" ? `[${escaped(name)}](psst-thread:${id})` : `**${escaped(name)}**`;
      });
      from = end;
    } else if ("children" in node && node.type !== "link" && node.type !== "linkReference") node.children.forEach(visit);
  };
  visit(fromMarkdown(text));
  return result + text.slice(from);
}
