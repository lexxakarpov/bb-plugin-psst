import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { posix } from "node:path";
import { z } from "zod";

/** A file that bb keeps for a project, as a message refers to it. bb says whether it is a picture or any other file. */
export const attachment = z.object({
  type: z.enum(["localImage", "localFile"]),
  path: z.string().min(1).max(2000),
  name: z.string().max(1000).optional(),
  mimeType: z.string().max(300).optional(),
  sizeBytes: z.number().int().nonnegative().optional(),
});
export type Attachment = z.infer<typeof attachment>;

/** Hands a file to bb, which has its own limit for the size and says so. */
export async function attach(bb: BbPluginApi, projectId: string, name: string, mimeType: string, bytes: Uint8Array): Promise<Attachment> {
  const kept = attachment.parse(await bb.sdk.projects.attachments.upload({ projectId, clientFile: bytes, filename: name, mimeType }));
  // For bb a drawing is a picture, too, but models only see these. The others are files to them, which they can read.
  return /^image\/(png|jpeg|gif|webp)$/.test(mimeType) ? kept : { ...kept, type: "localFile" };
}

/** What a file was called, as far as bb has kept that in its path: `plan-1798447874178-isyjp2.md`. */
export const givenName = (path: string) => posix.basename(path).replace(/-\d{13}-[a-z0-9]+(?=(\.[^.]*)?$)/i, "");

const folderOf = (bb: BbPluginApi) => posix.join(bb.server.experimental_dataDir, "attachments");

/** Where bb keeps it. */
export function placeOfAttachment(bb: BbPluginApi, projectId: string, path: string): string {
  const folder = posix.join(folderOf(bb), projectId);
  const place = posix.resolve(folder, path);
  if (!place.startsWith(folder + "/")) throw new Error("The file is not among the attachments");
  return place;
}
export const isAttachment = (bb: BbPluginApi, path: string) => path.startsWith(folderOf(bb) + "/");
