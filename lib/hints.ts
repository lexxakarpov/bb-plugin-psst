import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";

type Sdk = Pick<BbPluginApi["sdk"], "projects" | "environments" | "threads">;
export type Listed = Awaited<ReturnType<Sdk["projects"]["commands"]>>["commands"][number];
export type Actions = Awaited<ReturnType<BbPluginApi["sdk"]["providers"]["list"]>>[number]["composerActions"];
type Sign = "/" | "$";

/** A skill or a command the agent knows. The rules for which of them are offered are those of bb's own field. */
export interface Command {
  name: string;
  about: string | null;
  /** What may follow it. */
  hint: string | null;
  source: Listed["source"];
  origin: Listed["origin"];
  /** Changes how the agent goes about the message, and bb has a sign for it. */
  way: "plan" | "goal" | null;
  /** What is typed to get it. */
  signs: Sign[];
  /** It says all there is to say, and goes as soon as it is chosen. */
  goes: boolean;
}
/** A file or a folder an “@” may mean. */
export interface Found {
  /** From the folder the agent works in, or the whole way if it is in another one. */
  path: string;
  name: string;
  folder: boolean;
  /** bb keeps it for the thread, outside of the project. */
  stored: boolean;
}

/** bb itself says nothing about these. */
const ABOUT = { plan: "Makes a plan first", goal: "Sets a goal to work towards" };

/** `told`: what the agent itself has named in this thread. Null: there is no thread yet. */
export function commandsOf(actions: Actions, listed: readonly Listed[], told: readonly Listed[] | null): Command[] {
  const signs = actions.flatMap((action) => (action.kind === "skills" ? [action.trigger as Sign] : []));
  const slash = signs.filter((sign) => sign === "/");
  const known = new Set(listed.map(({ name }) => name));
  const toCommand = (one: Listed): Command => ({
    name: one.name,
    about: one.description?.replace(/\s+/g, " ").trim() || null,
    hint: one.argumentHint,
    source: one.source,
    origin: one.origin,
    way: null,
    signs: one.source === "skill" ? signs : slash,
    goes: one.submitOnSelect,
  });
  const all: Command[] = [
    ...actions.flatMap((action): Command[] => {
      if (action.kind === "skills") return [];
      const { name, trigger } = action.command;
      return [{ name, about: ABOUT[action.kind], hint: null, source: "command", origin: "user", way: action.kind, signs: signs.filter((sign) => sign === trigger), goes: false }];
    }),
    ...(told ?? []).filter(({ name }) => !known.has(name)).map((one) => ({ ...toCommand(one), signs: slash })),
    // A new thread has nothing yet that could be made shorter or forgotten.
    ...listed.filter((one) => told || one.source !== "command" || one.origin !== "builtin" || !["compact", "clear"].includes(one.name)).map(toCommand),
  ];
  const seen = new Set<string>();
  return all.filter(({ source, name, signs }) => {
    const key = `${source}:${name}`;
    if (!signs.length || seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

const id = z.string().min(1).max(200);
/** Where the message is going to: a thread, or a new one in this project. */
const thread = z.strictObject({ threadId: id });
export const commandsQuery = z.union([thread, z.strictObject({ projectId: id, providerId: id, model: id.optional() })]);
const words = { query: z.string().trim().min(1).max(200) };
export const pathsQuery = z.union([thread.extend(words), z.strictObject({ projectId: id, ...words })]);

interface Known {
  actionsOf: (providerId: string) => Actions;
  isPersonal: (projectId: string) => boolean;
  /** The machine of a task that belongs to no project. */
  hostOf: (providerId: string, model?: string) => string | undefined;
  toldIn: (threadId: string) => readonly Listed[];
}

export async function findCommands(sdk: Sdk, where: z.infer<typeof commandsQuery>, { actionsOf, isPersonal, hostOf, toldIn }: Known): Promise<Command[]> {
  const signal = AbortSignal.timeout(20_000);
  if ("threadId" in where) {
    const { projectId, providerId, environmentId } = await sdk.threads.get(where);
    const asked = { projectId, provider: providerId, signal };
    const { commands } = await sdk.projects.commands(environmentId ? { ...asked, environmentId } : asked);
    return commandsOf(actionsOf(providerId), commands, toldIn(where.threadId));
  }
  const { projectId, providerId, model } = where;
  const hostId = isPersonal(projectId) ? hostOf(providerId, model) : undefined;
  const asked = { projectId, provider: providerId, signal };
  const { commands } = await sdk.projects.commands(hostId ? { ...asked, hostId } : asked);
  return commandsOf(actionsOf(providerId), commands, null);
}

const MOST = 8;
export async function findPaths(sdk: Sdk, where: z.infer<typeof pathsQuery>, { isPersonal }: Pick<Known, "isPersonal">): Promise<Found[]> {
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
  let asking: ReturnType<typeof read>[];
  if ("threadId" in where) {
    const { threadId } = where;
    const { environmentId } = await sdk.threads.get({ threadId });
    asking = [
      ...(environmentId ? folders.map((folders) => read(false, sdk.environments.paths({ environmentId, folders, ...asked }))) : []),
      read(true, sdk.threads.storagePaths({ threadId, ...asked })),
    ];
  } else {
    const { projectId } = where;
    // There is no folder before such a thread begins.
    if (isPersonal(projectId)) return [];
    asking = folders.map((folders) => read(false, sdk.projects.paths({ projectId, folders, ...asked })));
  }
  return (await Promise.all(asking))
    .flat()
    .sort((one, other) => other.score - one.score || Number(one.stored) - Number(other.stored) || Number(other.folder) - Number(one.folder))
    .slice(0, MOST)
    .map(({ score: _score, ...found }) => found);
}
