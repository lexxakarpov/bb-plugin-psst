import type { Nodes } from "mdast";
import { fromMarkdown } from "mdast-util-from-markdown";
import { z } from "zod";

/** bb writes `@thread:thr_…`, with the number of a message after it or without, and `@project:proj_…`. */
const MENTION = /(?<![\w/@:])@(thread|project):([a-z]+_\w+)(?:#msg=\d+)?/g;
export type NameOf = (kind: "thread" | "project", id: string) => string | null;

export const mentionedThreads = (text: string) => [...text.matchAll(MENTION)].flatMap(([, kind, id]) => (kind === "thread" ? [id!] : []));
/** How each of them is written there. */
export const threadTags = (text: string) => new Map([...text.matchAll(MENTION)].flatMap(([whole, kind, id]) => (kind === "thread" ? [[id!, whole] as const] : [])));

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

const label = z.string().min(1).max(4000);
/** A command, a skill, a file or a folder picked from a list: the word that stands for it in the message, and what bb keeps beside it. */
export const mark = z.strictObject({
  text: z.string().min(2).max(4100),
  resource: z.discriminatedUnion("kind", [
    z.strictObject({
      kind: z.literal("command"),
      trigger: z.enum(["/", "$"]),
      name: label,
      source: z.enum(["skill", "command"]),
      origin: z.enum(["builtin", "project", "user"]),
      label,
      argumentHint: z.string().max(4000).nullable().default(null),
    }),
    z.strictObject({ kind: z.literal("path"), source: z.enum(["workspace", "thread-storage"]), entryKind: z.enum(["file", "directory"]), path: label, label }),
  ]),
});
export type Mark = z.infer<typeof mark>;

interface Place {
  start: number;
  end: number;
}
/** Where a word stands in a text, and is not a part of another one: `/review` is not in `/review-all`, nor `@src/` in `@src/app.ts`. */
export function placesOf(word: string, text: string): Place[] {
  const literal = word.replace(/[\\^$.*+?()[\]{}|/]/g, "\\$&");
  const places = text.matchAll(new RegExp(`(?<![\\p{L}\\d_./@:-])${literal}(?![\\p{L}\\d_]|[./-][\\p{L}\\d_]|:[\\p{L}_])`, "gu"));
  return [...places].map(({ index }) => ({ start: index, end: index + word.length }));
}
const meet = (one: Place, other: Place) => one.start < other.end && other.start < one.end;

/** All that bb keeps beside a text: the tags in it, and whatever was picked for it and is still there. */
export function mentionsIn(text: string, tags: readonly Tag[], marks: readonly Mark[]): (Tag | (Place & Pick<Mark, "resource">))[] {
  const all: (Tag | (Place & Pick<Mark, "resource">))[] = [...tags];
  for (const { text: word, resource } of [...marks].sort((one, other) => other.text.length - one.text.length)) {
    for (const place of placesOf(word, text)) if (!all.some((other) => meet(other, place))) all.push({ ...place, resource });
  }
  return all.sort((one, other) => one.start - other.start);
}

type Mentioned = Place & { resource: { kind: string } };
/** What was picked for a message that was sent, for changing it. */
export const marksOf = (text: string, mentions: readonly Mentioned[] = []): Mark[] =>
  mentions.flatMap(({ start, end, resource }) => mark.safeParse({ text: text.slice(start, end), resource }).data ?? []);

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

/** The files and folders in a message of the user lead to them, as in bb. Their names are no markup. */
export function linkPaths(text: string, mentions: readonly Mentioned[] = []): string {
  return mentions.toSorted((one, other) => other.start - one.start).reduce((left, { start, end, resource }) => {
    if (resource.kind !== "path" || end > text.length) return left;
    const { path, label, source } = resource as Extract<Mark["resource"], { kind: "path" }>;
    const name = "@" + escaped(label);
    const link = source === "workspace" ? `[${name}](${encodeURI(path).replace(/[()#?]/g, (sign) => "%" + sign.charCodeAt(0).toString(16))})` : `**${name}**`;
    return left.slice(0, start) + link + left.slice(end);
  }, text);
}
