import { createHash } from "node:crypto";
import { existsSync } from "node:fs";
import { readdir, readFile } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

/** The files the app is made from, by their path. They also travel to Macs that the plugin is not on. */
export type Sources = Record<string, string>;

/** They lie beside the code of the plugin, which runs from `dist` or right from its own folder. */
export function ownSources() {
  const found = ["../native/", "./native/", "../../native/"].map((path) => fileURLToPath(new URL(path, import.meta.url))).find((path) => existsSync(join(path, "Package.swift")));
  if (!found) throw new Error("The folder of the plugin has no sources of the app. Install Psst again.");
  return found;
}

export async function readSources(folder: string): Promise<Sources> {
  const swift = (await readdir(join(folder, "Sources"), { recursive: true })).filter((path) => path.endsWith(".swift")).map((path) => "Sources/" + path);
  const paths = ["Package.swift", "Info.plist", "build.sh", "certificate.sh", ...swift];
  return Object.fromEntries(await Promise.all(paths.map(async (path) => [path, await readFile(join(folder, path), "utf8")])));
}

/** Another one when the app has to be made anew. How a certificate is made changes nothing in it. */
export function printOf({ "certificate.sh": _, ...sources }: Sources) {
  return createHash("sha256").update(JSON.stringify(Object.entries(sources).sort())).digest("hex");
}
