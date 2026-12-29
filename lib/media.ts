import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { posix } from "node:path";
import { z } from "zod";
import { seenImage, type SeenElsewhere } from "./seen.ts";

const MAX_BYTES = 24 * 1024 * 1024;
const MAX_PAGE_BYTES = 5 * 1024 * 1024;

export const mediaQuery = z.strictObject({
  threadId: z.string().trim().min(1).max(200),
  source: z.enum(["workspace", "thread-storage", "attachment", "absolute"]),
  path: z.string().min(1).max(2000),
  seq: z.coerce.number().int().positive().optional(),
});
type MediaQuery = z.infer<typeof mediaQuery>;

/** The folder of a thread, and the machine it is on. */
export async function root(bb: BbPluginApi, threadId: string, source: "workspace" | "thread-storage") {
  if (source === "thread-storage") {
    const { storageRootPath, hostId } = await bb.sdk.threads.storageLocation({ threadId });
    return { rootPath: storageRootPath, hostId, files: `/api/v1/threads/${encodeURIComponent(threadId)}/thread-storage/files/` };
  }
  const thread = await bb.sdk.threads.get({ threadId, include: "environment" });
  const environment = "environment" in thread ? thread.environment : null;
  if (!environment?.path || !environment.hostId) throw new Error("This thread has no folder");
  return {
    rootPath: environment.path,
    hostId: environment.hostId,
    files: `/api/v1/environments/${encodeURIComponent(environment.id)}/files/`,
  };
}

/** Reads a file named in a message. Relative paths may not leave the thread's own folder. */
async function read(bb: BbPluginApi, { threadId, source, path }: MediaQuery) {
  if (source === "attachment") {
    const { projectId } = await bb.sdk.threads.get({ threadId });
    const { bytes, mimeType } = await bb.sdk.projects.attachments.read({ projectId, path });
    return { bytes, mimeType, base: null, path: null, hostId: null };
  }
  if (source === "absolute") {
    // A thread without a folder is on the machine of bb itself.
    const hostId = await root(bb, threadId, "workspace").then((place) => place.hostId, () => undefined);
    const file = await bb.sdk.files.read({ path, hostId });
    return { bytes: Buffer.from(file.content, file.contentEncoding), mimeType: file.mimeType ?? "", base: null, path, hostId: hostId ?? null };
  }
  const place = await root(bb, threadId, source);
  const full = posix.resolve(place.rootPath, path);
  if (!full.startsWith(place.rootPath + "/")) throw new Error("The file is outside the thread’s folder");
  const file = await bb.sdk.files.read({ path: full, hostId: place.hostId, rootPath: place.rootPath });
  return {
    bytes: Buffer.from(file.content, file.contentEncoding),
    mimeType: file.mimeType ?? "",
    base: place.files + posix.relative(place.rootPath, full).split("/").map(encodeURIComponent).join("/"),
    path: full,
    hostId: place.hostId,
  };
}

export async function readImage(bb: BbPluginApi, query: MediaQuery, elsewhere?: SeenElsewhere) {
  const seen = query.seq ? await seenImage(bb, query.threadId, query.path, query.seq, elsewhere).catch(() => null) : null;
  const { bytes, mimeType } =
    seen ??
    (await read(bb, query).catch((error) => {
      throw (error as { status?: number }).status === 404 ? new Error("the file is gone") : error;
    }));
  if (!mimeType.startsWith("image/")) throw new Error("This is not a picture");
  if (bytes.byteLength > MAX_BYTES) throw new Error("The picture is too large");
  return { bytes, mimeType };
}

/** The Mac of an app that is not on the machine of bb, and where it finds the files of its pages. */
export interface Caller {
  mac: string;
  pages: string;
}

/** An inline-vis file: its text, where it is, and the address it has with bb, from which its relative assets load. */
export async function readPage(bb: BbPluginApi, query: MediaQuery, caller: Caller | null = null) {
  if (query.source !== "workspace" && query.source !== "thread-storage") throw new Error("Invalid source");
  const [{ bytes, base, path, hostId }, { primaryHostId }] = await Promise.all([read(bb, query), bb.sdk.system.config()]);
  if (bytes.byteLength > MAX_PAGE_BYTES) throw new Error("The page is too large");
  const content = new TextDecoder().decode(bytes);
  const markdown = /\.(md|markdown)$/i.test(query.path);
  // `here`: it is on this Mac.
  return { markdown, content, base: base && (caller ? caller.pages + base : new URL(base, bb.server.loopbackBaseUrl).href), path, here: hostId === (caller?.mac ?? primaryHostId) };
}
