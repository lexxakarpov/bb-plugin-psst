import type { BbPluginApi } from "@get-bb/plugin-sdk";
import type { Nodes } from "mdast";
import { fromMarkdown } from "mdast-util-from-markdown";
import { createHash } from "node:crypto";
import { homedir } from "node:os";
import { posix } from "node:path";
import { z } from "zod";
import { givenName, isAttachment, placeOfAttachment } from "./attachments.ts";
import { root } from "./media.ts";
import { type ChatPart, splitMessage } from "./parts.ts";
import { readPatch } from "./results.ts";

/** More than this nobody reads in a notch, and laying it out would hold the window up. */
const MAX_CHARS = 300_000;

export const fileQuery = z.strictObject({
  threadId: z.string().trim().min(1).max(200),
  /** As it is written in a message, or a path. */
  link: z.string().min(1).max(4000),
  /** The file it is written in, if that is no message. */
  from: z.string().startsWith("/").max(4000).optional(),
  /** The `mark` of what the island shows already. */
  known: z.string().max(100).optional(),
  /** What a file that was sent with a message is called. `link` is its path among the attachments then. */
  attached: z.string().min(1).max(1000).optional(),
  /** What is new in it is asked for, and not the file itself. `link` is its path in the project then. */
  changed: z.literal("1").optional(),
});
type FileQuery = z.infer<typeof fileQuery>;
/** A file by its full path, as `readFile` has found it. */
export const placeQuery = z.strictObject({ threadId: fileQuery.shape.threadId, path: z.string().startsWith("/").max(4000) });

/** A file that a message or another file links to. */
export interface LinkedFile {
  path: string;
  name: string;
  /** The folder it is in, as short as it can be said. */
  place: string;
  /** Another one when the file has changed. */
  mark: string;
  /** What is in it. Null: nothing new, or it is not for the island. */
  parts: ChatPart[] | null;
  /** Neither text nor a picture: something on this Mac has to open it. */
  outside: boolean;
  /** It is on this Mac. */
  here: boolean;
  /** bb keeps it for the message it was sent with. It should stay as it was then. */
  attached: boolean;
  /** `parts` say what is new in it, and not what is in it. */
  changed: boolean;
  /** Where in the file the link leads: a line of code, or a heading or other words that stand there. */
  at: { line: number } | { heading: string } | { text: string } | null;
}

const decoded = (text: string) => {
  try {
    return decodeURIComponent(text);
  } catch {
    return text;
  }
};

/** `src/a.ts:12`, `src/a.ts#L12` and `plan.md#second-step`, also as `file://`. */
export function readLink(link: string) {
  const [, whole = "", mark = ""] = /^([^#]*)(?:#(.*))?$/s.exec(link.replace(/^file:\/\/(localhost)?(?=\/)/i, ""))!;
  const [, path = whole, row] = /^(.+?):(\d+)(?:[-:]\d+)*$/s.exec(whole) ?? [];
  const line = row ?? /^L(\d+)/.exec(mark)?.[1];
  return { path: decoded(path), line: line ? Number(line) : null, heading: line || !mark ? null : decoded(mark) };
}

/** Where a path may lead. In a document it counts from there, or, as many write it, from the folder of the project. */
export function placesOf(path: string, folder: string | null, from?: string, home = homedir()): string[] {
  if (!path) return from ? [from] : [];
  if (path.startsWith("~/")) return [posix.join(home, path.slice(2))];
  const places = path.startsWith("/") ? [path] : from ? [posix.resolve(posix.dirname(from), path)] : [];
  if (folder) places.push(posix.join(folder, path));
  return [...new Set(places)];
}

const textOf = (node: Nodes): string => ("value" in node ? node.value : "children" in node ? node.children.map(textOf).join("") : "");
/** What bb and GitHub call a heading in a link. */
const slug = (text: string) => text.trim().toLowerCase().replace(/[^\p{L}\p{N}\p{M}\s_-]/gu, "").replace(/\s/g, "-");

/** The words of a heading, or of a line, as they are seen: without marks, and from a table only the longest cell. */
function wordsAt(text: string, line: number | null, heading: string | null): LinkedFile["at"] {
  if (heading !== null) {
    const wanted = slug(heading);
    let found: string | null = null;
    const visit = (node: Nodes) => {
      if (found !== null) return;
      if (node.type === "heading" && slug(textOf(node)) === wanted) found = textOf(node);
      else if ("children" in node) node.children.forEach(visit);
    };
    visit(fromMarkdown(text));
    return found === null ? null : { heading: found };
  }
  if (line === null) return null;
  const row = text.split("\n").slice(line - 1).find((row) => /[\p{L}\p{N}]/u.test(row));
  if (!row) return null;
  const cells = textOf(fromMarkdown(row.trim())).split("|").map((cell) => cell.replace(/^\s*\[[ xX]\]\s/, "").trim());
  const words = cells.reduce((longest, cell) => (cell.length > longest.length ? cell : longest)).slice(0, 60);
  return words ? { text: words } : null;
}

/** HTML in a document is there for its looks, which it has only in a browser. Its words and pictures stay. */
function withoutTags(text: string): string {
  if (!/<[a-z!/]/i.test(text)) return text;
  let result = "";
  let from = 0;
  const visit = (node: Nodes) => {
    if (node.type === "html") {
      const [start, end] = [node.position!.start.offset!, node.position!.end.offset!];
      result += text.slice(from, start);
      // A row of a table has to stay one line.
      const inTable = /^\s*\|/.test(text.slice(text.lastIndexOf("\n", start - 1) + 1, start));
      result += node.value.replace(/<!--[\s\S]*?-->|<\/?([a-z][\w-]*)[^>]*>/gi, (tag, name?: string) => {
        if (/^br$/i.test(name ?? "")) return inTable ? " " : "  \n";
        if (!/^img$/i.test(name ?? "")) return "";
        const value = (key: string) => new RegExp(`\\b${key}\\s*=\\s*["']([^"']*)["']`, "i").exec(tag)?.[1] ?? "";
        return value("src") && `![${value("alt")}](<${value("src")}>)`;
      });
      from = end;
    } else if ("children" in node) node.children.forEach(visit);
  };
  visit(fromMarkdown(text));
  return result + text.slice(from);
}

const fenced = (text: string, language = "") => {
  const fence = "`".repeat(Math.max(2, ...[...text.matchAll(/`+/g)].map(([ticks]) => ticks.length)) + 1);
  return `${fence}${language}\n${text}\n${fence}`;
};

/** A Markdown document as the parts of a message. */
export function documentParts(text: string, path: string): ChatPart[] {
  // What stands above the document proper would be read as a line and a heading.
  const [front = "", about = ""] = /^---\n(?:([\s\S]*?)\n)?---[ \t]*(?:\n|$)/.exec(text) ?? [];
  const body = withoutTags(text.slice(front.length));
  const parts = splitMessage(about.trim() ? `${fenced(about, "yaml")}\n\n${body}` : body);
  // In a document pictures count from its own folder.
  return parts.map((part) =>
    part.kind === "image" && part.source === "workspace" ? { ...part, source: "absolute", path: posix.resolve(posix.dirname(path), part.path) } : part,
  );
}

/** Where it is, for a person: from the folder of the project on, or from the home folder. */
function placeOf(path: string, folder: string | null): string {
  const place = posix.dirname(path);
  if (folder && (place === folder || place.startsWith(folder + "/"))) return posix.join(posix.basename(folder), posix.relative(folder, place));
  // It may be on another machine, with another home.
  return place.replace(/^\/(Users|home)\/[^/]+(?=\/|$)/, "~");
}

const status = (error: unknown) => (error as { status?: number } | null)?.status;

/** The folder of a thread, and the machine a file is on: attachments are with bb itself, wherever the thread works. */
async function machine(bb: BbPluginApi, threadId: string) {
  const [folder, { primaryHostId }] = await Promise.all([root(bb, threadId, "workspace").catch(() => null), bb.sdk.system.config()]);
  return { folder, primaryHostId, hostOf: (path: string) => (isAttachment(bb, path) ? null : folder?.hostId) ?? primaryHostId ?? undefined };
}

/** `mac`: where the app is, if not on the machine of bb. */
export async function readFile(bb: BbPluginApi, { threadId, link, from, known, attached, changed }: FileQuery, mac?: string): Promise<LinkedFile> {
  const target = readLink(link);
  const { folder, primaryHostId, hostOf } = await machine(bb, threadId);
  const folderPath = folder?.rootPath ?? null;
  if (changed && folder) {
    const full = posix.resolve(folder.rootPath, decoded(link));
    const patch = await readPatch(bb, threadId, posix.relative(folder.rootPath, full));
    if (patch) {
      const mark = createHash("sha256").update(patch.text).digest("hex");
      const parts = (): ChatPart[] => [{ kind: "text", text: fenced(patch.text, "diff") }, ...(patch.whole ? [] : [{ kind: "text" as const, text: "*More has changed than is shown here.*" }])];
      return { path: full, name: posix.basename(full), place: placeOf(full, folder.rootPath), mark, parts: mark === known ? null : parts(), outside: false, here: folder.hostId === (mac ?? primaryHostId), attached: false, changed: true, at: null };
    }
  }
  const away = folder && folder.hostId !== primaryHostId && target.path.startsWith("~/");
  const home = away ? (await bb.sdk.hosts.directory({ hostId: folder.hostId })).directory : undefined;
  const paths =
    attached === undefined
      ? // A name may also look like a place in a file.
        [...placesOf(target.path, folderPath, from, home), ...(from && !target.path ? [] : placesOf(decoded(link), folderPath, from, home))]
      : [link.startsWith("/") ? link : placeOfAttachment(bb, (await bb.sdk.threads.get({ threadId })).projectId, link)];
  for (const path of new Set(paths)) {
    const kept = isAttachment(bb, path), hostId = hostOf(path), here = hostId === (mac ?? primaryHostId);
    const about = { path, name: attached ?? (kept ? givenName(path) : posix.basename(path)), place: kept ? "attached" : placeOf(path, folderPath), here, attached: kept, changed: false };
    const elsewhere = (): LinkedFile => ({ ...about, mark: "", parts: null, outside: true, at: null });
    const isFolder = () => (hostId ? bb.sdk.hosts.directory({ hostId, path }).then(() => true, () => false) : false);
    const file = await bb.sdk.files.read({ path, hostId }).catch(async (error) => {
      // Also if something on the way there is no folder.
      if (status(error) === 404 || /\bENOTDIR\b/.test(String(error))) return null;
      const large = status(error) === 413, folder = !large && (await isFolder());
      if (!large && !folder) throw error;
      if (here) return elsewhere();
      throw new Error(`“${about.name}” is on another machine, and ${large ? "too large to be brought here" : "a folder"}.`);
    });
    if (!file) continue;
    if ("outside" in file) return file;

    const shown = (parts: () => ChatPart[], at: LinkedFile["at"] = null): LinkedFile => ({
      ...about,
      mark: file.sha256,
      parts: file.sha256 === known ? null : parts(),
      outside: false,
      at,
    });
    if (file.mimeType?.startsWith("image/")) return shown(() => [{ kind: "image", source: "absolute", path, alt: "", mark: file.sha256 }]);
    // For bb text is what reads as UTF-8, and other files may do that too.
    const isText = file.contentEncoding === "utf8" && !file.content.includes("\0") && file.mimeType !== "application/pdf";
    // Pages are for the browser.
    if (!isText || (here && /\.x?html?$/i.test(path))) return elsewhere();

    const whole = file.content.replace(/\r\n?/g, "\n");
    const text = whole.length > MAX_CHARS ? whole.slice(0, whole.lastIndexOf("\n", MAX_CHARS) + 1 || MAX_CHARS) : whole;
    const rest: ChatPart[] = text.length < whole.length ? [{ kind: "text", text: `*The file goes on: this is the first ${Math.round((text.length / whole.length) * 100)} % of it.*` }] : [];
    if (/\.(md|markdown|mdx)$/i.test(path)) {
      return shown(() => [...documentParts(text, path), ...rest], wordsAt(text, target.line, target.heading));
    }
    // The empty lines it begins with are not shown.
    const skipped = /^\n*/.exec(text)![0].length;
    return shown(() => (text.trim() ? [{ kind: "text", text: fenced(text.slice(skipped).trimEnd()) }, ...rest] : []), target.line === null ? null : { line: Math.max(1, target.line - skipped) });
  }
  throw new Error(`There is no file ${(attached ?? target.path) || decoded(link)}`);
}

export async function readBytes(bb: BbPluginApi, { threadId, path }: z.infer<typeof placeQuery>) {
  const { hostOf } = await machine(bb, threadId);
  const file = await bb.sdk.files.read({ path, hostId: hostOf(path) });
  return Buffer.from(file.content, file.contentEncoding);
}
