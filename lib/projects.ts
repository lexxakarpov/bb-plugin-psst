import { mkdir, rmdir } from "node:fs/promises";
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";
import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";

/** A name that is also a folder name: no path in it, and not hidden. */
export const projectName = z
  .string()
  .trim()
  .min(1)
  .max(80)
  .regex(/^[^./\\:\p{Cc}][^/\\:\p{Cc}]*$/u);

/** "~/projects" as a path. */
export function folderOf(typed: string, home = homedir()) {
  const path = typed.trim().replace(/^~(?=\/|$)/, home);
  if (!isAbsolute(path)) throw new Error(`The folder for new projects is no full path: ${typed}. Change it in the settings of Psst in bb.`);
  return path;
}

/**
 * Makes a project without asking where: it goes into `folder` under its own name. A folder that is already there is
 * taken as it is, the way bb itself does with a chosen folder.
 */
export async function createProject(bb: Pick<BbPluginApi, "sdk">, name: string, folder: string) {
  const { projects, system } = bb.sdk;
  const [listed, { primaryHostId }] = await Promise.all([projects.list(), system.config()]);
  const same = listed.find((project) => project.name.toLowerCase() === name.toLowerCase());
  if (same) throw new Error(`bb already has a project called ${same.name}. Choose another name.`);
  if (!primaryHostId) throw new Error("bb has not connected its own machine yet. Try again in a minute.");
  const path = join(folder, name);
  const made = await mkdir(path, { recursive: true });
  try {
    const project = await projects.create({ name, source: { type: "local_path", hostId: primaryHostId, path } });
    return { projectId: project.id };
  } catch (error) {
    // Only a folder made a moment ago, and only while it is empty.
    if (made) await rmdir(path).catch(() => {});
    throw error;
  }
}
