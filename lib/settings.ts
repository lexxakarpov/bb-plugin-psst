import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";

const readAfter = z.number().min(0).max(3600);
const darkness = z.number().int().min(0).max(10);
/** Read by the window (PsstCore/Shortcuts.swift). */
const shortcuts = z.string().max(4000);

export function defineSettings(bb: BbPluginApi) {
  return bb.settings.define({
    enabled: { type: "boolean", label: "Show Psst", default: true },
    autoSend: { type: "boolean", label: "Send a dictation after a pause, without saying “send it”", default: false },
    autoSendSeconds: {
      type: "number",
      label: "How long that pause is, in seconds",
      experimental_schema: z.number().min(1).max(10),
      default: 2,
    },
    router: {
      type: "string",
      label: "Models that find the project, model and commands in your words (in order, separated by commas)",
      experimental_schema: z.string().max(400),
      default: "claude-code/claude-sonnet-5-6, codex/gpt-6-luna",
    },
    readAfterSeconds: {
      type: "number",
      label: "How long a finished thread has to stay open in Psst to count as read, in seconds",
      experimental_schema: readAfter,
      default: 5,
    },
    sidebar: { type: "boolean", label: "Keep the list of threads at the left of the window, also beside an open chat", default: false },
    sideChat: {
      type: "select",
      label: "Where a side chat or a file opens",
      options: ["below", "beside"],
      experimental_optionLabels: { below: "Below its thread", beside: "Beside its thread" },
      default: "below",
    },
    widen: { type: "boolean", label: "Widen the window by itself for as long as chats or files stand side by side", default: true },
    groupByProject: { type: "boolean", label: "Group threads by project", default: false },
    darkness: {
      type: "number",
      label: "How dark the open window is, from 0 (clear glass) to 10 (almost black)",
      experimental_schema: darkness,
      default: 3,
    },
    liveEyes: { type: "boolean", label: "Lively eyes in the notch: they blink, and look around while threads work", default: true },
    sounds: { type: "boolean", label: "Sounds", default: true },
    shortcuts: {
      type: "string",
      label: "Your own shortcuts, one per line (wide = option+right, command+e; nothing behind the sign: none). Easier in Psst itself: Settings, Shortcuts",
      experimental_multiline: true,
      experimental_schema: shortcuts,
      default: "",
    },
    aliases: {
      type: "string",
      label: "Other names you use for projects, one per line in any language (my shop = webshop)",
      experimental_multiline: true,
      experimental_schema: z.string().max(4000),
      default: "",
    },
  });
}

export type SettingsHandle = ReturnType<typeof defineSettings>;
export type PsstSettings = Awaited<ReturnType<SettingsHandle["get"]>>;

/** What the island itself may change. */
export const settingsPatch = z
  .strictObject({
    autoSend: z.boolean(),
    readAfterSeconds: readAfter,
    sidebar: z.boolean(),
    sideChat: z.enum(["below", "beside"]),
    widen: z.boolean(),
    groupByProject: z.boolean(),
    darkness,
    liveEyes: z.boolean(),
    sounds: z.boolean(),
    shortcuts,
  })
  .partial();

/** Parses "my shop = webshop" lines into { alias, project } pairs. */
export function parseAliases(source: string) {
  return source.split(/\r?\n/).flatMap((line) => {
    const [alias, project, ...rest] = line.split("=").map((part) => part.trim());
    return alias && project && !rest.length ? [{ alias, project }] : [];
  });
}
