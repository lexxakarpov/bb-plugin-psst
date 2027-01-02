import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";
import { atOnce, MODES, resultSettings, smartReading } from "bb-plugin-quiet-input/core";
import { READERS } from "bb-plugin-quiet-input/server";
import { monochrome, sorting } from "bb-plugin-quiet-sidebar/core";

const readAfter = z.number().min(0).max(3600);
const darkness = z.number().int().min(0).max(10);
const projectsFolder = z.string().trim().max(1000).regex(/^(~|\/)/, "Begin with / or ~");
/** Read by the window (PsstCore/Shortcuts.swift). */
const shortcuts = z.string().max(4000);
/** What a thread offers while the pointer is on it. The names are those of the window (PsstCore/Deed.swift). */
const MOST = 3;
const named = (value: string) => value.split(/[\s,]+/).filter((name) => name && name !== "none");
const buttons = z.string().max(200).refine((value) => named(value).length <= MOST, `${MOST} buttons at most`);

/** Quiet Sidebar says it for phones, too. Psst is only on a Mac, so here it is on or off. */
export const monochromeIcons = { label: monochrome.label, description: monochrome.description.split(". ").slice(0, 2).join(". ") + "." };

/** The same names in the same order as in the settings of the window. What only bb has comes last. */
export function defineSettings(bb: BbPluginApi) {
  return bb.settings.define({
    enabled: { type: "boolean", label: "Show Psst", default: true },

    darkness: {
      type: "number",
      label: "Darkness",
      description: "Of the glass of the open window, from 0 (clear) to 10 (almost black).",
      experimental_schema: darkness,
      default: 5,
    },
    liveEyes: { type: "boolean", label: "Lively eyes", description: "They blink, and look around while threads work.", default: true },
    monochrome: { type: "boolean", ...monochromeIcons, default: false },

    sidebar: { type: "boolean", label: "Sidebar", description: "Keeps the list of threads at the left, also beside an open chat.", default: true },
    widen: { type: "boolean", label: "Widen for two columns", description: "For as long as chats or files stand side by side.", default: true },
    sideChat: {
      type: "select",
      label: "Side chats and files",
      description: "Where they open.",
      options: ["below", "beside"],
      experimental_optionLabels: { below: "Below the thread", beside: "Beside the thread" },
      default: "below",
    },
    showChanges: { type: "boolean", ...resultSettings.changes, default: false },
    showPullRequest: { type: "boolean", ...resultSettings.pull, default: false },

    workspace: {
      type: "select",
      label: "New threads work in",
      description: "A worktree is a copy of the project on a branch of its own. Projects without Git always use their folder.",
      options: ["folder", "worktree"],
      experimental_optionLabels: { folder: "The project folder", worktree: "A new worktree" },
      default: "folder",
    },
    permissionMode: {
      type: "select",
      label: "Permissions of new threads",
      description: "What you choose in the window below the effort stays here for the next tasks. An agent without it gets “Approve for me”, or “Full Access” if it lacks that too, as in bb.",
      options: ["project", ...MODES],
      experimental_optionLabels: { project: "As last used in the project", "accept-edits": "Accept Edits", auto: "Approve for me", full: "Full Access" },
      default: "project",
    },
    allAlerts: {
      type: "boolean",
      label: "Tell about all threads",
      description: "When one ends, fails or needs an answer, a note drops out of the notch. Otherwise only for threads started in Psst.",
      default: true,
    },
    groupByProject: { type: "boolean", label: "Group by project", description: "In the list of threads.", default: true },
    sortOrder: {
      type: "select",
      label: sorting.label,
      description: sorting.description,
      options: [...sorting.options],
      experimental_optionLabels: sorting.names,
      default: sorting.default,
    },
    buttons: {
      type: "string",
      label: "Buttons on a thread",
      description: "Shown while the pointer is on it, three at most. Easier in Psst itself: right-click a thread and drag a line of the menu to one of the places at its foot. Names: side, pin, archive, beside, read, rename, title, link, bb, subthread, or none.",
      experimental_schema: buttons,
      default: "side, pin, archive",
    },
    readAfterSeconds: {
      type: "number",
      label: "Mark as read after",
      description: "Seconds a finished thread has to stay open in Psst.",
      experimental_schema: readAfter,
      default: 5,
    },
    projectsFolder: {
      type: "string",
      label: "Projects folder",
      description: "A project made in Psst gets a folder with its name in here, on the machine of bb.",
      experimental_schema: projectsFolder,
      default: "~/projects",
    },

    smartReading: { type: "boolean", ...smartReading, default: true },
    router: {
      type: "string",
      label: "Models that read your words",
      description: "For smart reading. The first one that is there is used. A fast one is best.",
      experimental_schema: z.string().max(400),
      default: READERS,
    },
    sendAtOnce: { type: "boolean", ...atOnce, default: false },
    autoSend: { type: "boolean", label: "Send after a pause", description: "Sends a dictation without waiting for “send it”.", default: false },
    autoSendSeconds: { type: "number", label: "Length of that pause", description: "In seconds.", experimental_schema: z.number().min(1).max(10), default: 2 },
    sounds: { type: "boolean", label: "Sounds", default: true },

    shortcuts: {
      type: "string",
      label: "Shortcuts",
      description: "Easier in Psst itself: Settings, Shortcuts. Here one per line, only what you have changed: wide = option+], command+e. Nothing behind the sign: none.",
      experimental_multiline: true,
      experimental_schema: shortcuts,
      default: "",
    },

    aliases: {
      type: "string",
      label: "Other names of projects",
      description: "What you call them when you speak, in any language, one per line: my shop = webshop",
      experimental_multiline: true,
      experimental_schema: z.string().max(4000),
      default: "",
    },
  });
}

export type SettingsHandle = ReturnType<typeof defineSettings>;
export type PsstSettings = Awaited<ReturnType<SettingsHandle["get"]>>;

/** The models that read the words. Empty: nobody does, and everything is chosen by hand. */
export const readersOf = ({ smartReading, router }: Pick<PsstSettings, "smartReading" | "router">) => (smartReading ? router.trim() : "");

/** What the island itself may change. */
export const settingsPatch = z
  .strictObject({
    smartReading: z.boolean(),
    sendAtOnce: z.boolean(),
    autoSend: z.boolean(),
    readAfterSeconds: readAfter,
    sidebar: z.boolean(),
    sideChat: z.enum(["below", "beside"]),
    showChanges: z.boolean(),
    showPullRequest: z.boolean(),
    workspace: z.enum(["folder", "worktree"]),
    permissionMode: z.enum(MODES),
    allAlerts: z.boolean(),
    widen: z.boolean(),
    groupByProject: z.boolean(),
    sortOrder: z.enum(sorting.options),
    buttons,
    darkness,
    liveEyes: z.boolean(),
    monochrome: z.boolean(),
    sounds: z.boolean(),
    projectsFolder,
    shortcuts,
  })
  .partial();
