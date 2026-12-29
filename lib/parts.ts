import type { Nodes } from "mdast";
import { directiveFromMarkdown } from "mdast-util-directive";
import { fromMarkdown } from "mdast-util-from-markdown";
import { directive } from "micromark-extension-directive";

/** Where a file named in a message lives. */
export type MediaSource = "workspace" | "thread-storage" | "attachment" | "absolute" | "web";
export type ChatPart =
  | { kind: "text"; text: string }
  /** `seq`: the event in which an agent looked at the picture. `mark`: another one when the picture has changed. `link`: where a click on it leads. */
  | { kind: "image"; source: MediaSource; path: string; alt: string; seq?: number; mark?: string; link?: string }
  /** A file that was sent with the message. `path`: as bb names it among the attachments, or the full one. */
  | { kind: "file"; path: string; name: string; size: number | null }
  /** An inline-vis page: either a file or, for a fenced block, the page itself. */
  | { kind: "page"; source: "workspace" | "thread-storage"; path: string; html: string | null; height: number | null };

type Picture = Extract<ChatPart, { kind: "image" }>;

function imagePart(url: string, alt: string): Picture | null {
  if (/^(https?:|data:image\/)/i.test(url)) return { kind: "image", source: "web", path: url, alt };
  if (/^[a-z][a-z0-9+.-]*:/i.test(url)) return null;
  let path = url;
  try {
    path = decodeURIComponent(url);
  } catch {}
  return { kind: "image", source: path.startsWith("/") ? "absolute" : "workspace", path, alt };
}

/** The pictures of a link that holds nothing else. */
function linkedPictures(node: Nodes): Picture[] | null {
  if (node.type !== "link" || !node.children.some((child) => child.type === "image")) return null;
  const pictures: Picture[] = [];
  for (const child of node.children) {
    if (child.type === "text" && !child.value.trim()) continue;
    const part = child.type === "image" ? imagePart(child.url, child.alt ?? "") : null;
    if (!part) return null;
    pictures.push({ ...part, link: node.url });
  }
  return pictures;
}

function pagePart(node: Nodes): ChatPart | null {
  if (node.type === "code" && node.lang === "inline-vis" && node.value.trim()) {
    return { kind: "page", source: "workspace", path: "", html: node.value, height: null };
  }
  if (node.type !== "leafDirective" || node.name !== "inline-vis") return null;
  const { file, source = "workspace", height } = node.attributes ?? {};
  if (!file || (source !== "workspace" && source !== "thread-storage")) return null;
  const pixels = Number(height);
  return { kind: "page", source, path: file, html: null, height: pixels >= 80 && pixels <= 2000 ? pixels : null };
}

/** Splits a message into Markdown text, pictures and inline pages, in the order they were written. */
export function splitMessage(text: string): ChatPart[] {
  if (!text.includes("![") && !text.includes("inline-vis")) return [{ kind: "text", text }];
  const parts: ChatPart[] = [];
  let from = 0;
  const cut = (node: Nodes, found: ChatPart[]) => {
    const { start, end } = node.position!;
    const before = text.slice(from, start.offset).trim();
    if (before) parts.push({ kind: "text", text: before });
    parts.push(...found);
    from = end.offset!;
  };
  const tree = fromMarkdown(text, { extensions: [directive()], mdastExtensions: [directiveFromMarkdown()] });
  for (const block of tree.children) {
    const page = pagePart(block);
    if (page) {
      cut(block, [page]);
      continue;
    }
    // A picture inside a list or a table keeps its caption there and is drawn right after the block.
    const nested: ChatPart[] = [];
    const visit = (node: Nodes, inside = false) => {
      const linked = linkedPictures(node);
      const found = linked ?? (node.type === "image" ? [imagePart(node.url, node.alt ?? "")].filter((part) => part !== null) : []);
      // Taken out of a link that has words as well, it would leave half of the link behind.
      if (found.length && block.type === "paragraph" && !inside) cut(node, found);
      else if (found.length) nested.push(...found);
      else if ("children" in node) for (const child of node.children) visit(child, inside || node.type === "link" || node.type === "strong" || node.type === "emphasis");
    };
    visit(block);
    if (nested.length) {
      const { end } = block.position!;
      parts.push({ kind: "text", text: text.slice(from, end.offset).trim() }, ...nested);
      from = end.offset!;
    }
  }
  const rest = text.slice(from).trim();
  if (rest) parts.push({ kind: "text", text: rest });
  return parts;
}
