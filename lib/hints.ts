import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";

// The commands are found as in the field of Quiet Input. Files it has from bb, and the window asks for them here.
type Sdk = Pick<BbPluginApi["sdk"], "projects" | "environments" | "threads">;

/** A file or a folder an “@” may mean. */
export interface Found {
  /** From the folder the agent works in, or the whole way if it is in another one. */
  path: string;
  name: string;
  folder: boolean;
  /** bb keeps it for the thread, outside of the project. */
  stored: boolean;
}

const id = z.string().min(1).max(200);
/** Where the message is going to: a thread, or a new one in this project. `environmentId`: it joins the files of another one. */
const thread = z.strictObject({ threadId: id });
export const commandsQuery = z.union([thread, z.strictObject({ projectId: id, providerId: id, model: id.optional(), hostId: id.optional() })]);
const words = { query: z.string().trim().min(1).max(200) };
export const pathsQuery = z.union([thread.extend(words), z.strictObject({ projectId: id, hostId: id.optional(), environmentId: id.optional(), ...words })]);

const MOST = 8;
export async function findPaths(sdk: Sdk, where: z.infer<typeof pathsQuery>, { isPersonal }: { isPersonal: (projectId: string) => boolean }): Promise<Found[]> {
  const asked = { query: where.query, limit: 2 * MOST, includeFiles: true, includeDirectories: true, signal: AbortSignal.timeout(8_000) };
  type Entry = { kind: "file" | "directory"; path: string; name: string; score: number; folderPath?: string | null };
  const read = async (stored: boolean, paths: Promise<{ paths: readonly Entry[] }>) =>
    (await paths.catch(() => ({ paths: [] as Entry[] }))).paths.map(({ kind, path, name, score, folderPath }) => ({
      path: folderPath ? `${folderPath.replace(/\/+$/, "")}/${path}` : path,
      name,
      folder: kind === "directory",
      stored,
      score,
    }));
  const folders = ["main", "extra"] as const;
  const inFiles = (environmentId: string | null | undefined) => (environmentId ? folders.map((folders) => read(false, sdk.environments.paths({ environmentId, folders, ...asked }))) : []);
  let asking: ReturnType<typeof read>[];
  if ("threadId" in where) {
    const { threadId } = where;
    const { environmentId } = await sdk.threads.get({ threadId });
    asking = [
      ...inFiles(environmentId),
      read(true, sdk.threads.storagePaths({ threadId, ...asked })),
    ];
  } else {
    const { projectId, hostId, environmentId } = where;
    // There is no folder before such a thread begins.
    if (!environmentId && isPersonal(projectId)) return [];
    asking = environmentId ? inFiles(environmentId) : folders.map((folders) => read(false, sdk.projects.paths(hostId ? { projectId, hostId, folders, ...asked } : { projectId, folders, ...asked })));
  }
  return (await Promise.all(asking))
    .flat()
    .sort((one, other) => other.score - one.score || Number(one.stored) - Number(other.stored) || Number(other.folder) - Number(one.folder))
    .slice(0, MOST)
    .map(({ score: _score, ...found }) => found);
}
