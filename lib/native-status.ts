import { z } from "zod";

/** How Psst.app is doing: asked by bb's window, and told to it whenever that changes. */
export const nativeState = z.object({
  state: z.enum(["off", "building", "running", "failed"]),
  /** There was no Psst on this Mac before, so nobody knows yet where to look for it. */
  first: z.boolean(),
  problem: z.string().nullable(),
});
export type NativeState = z.infer<typeof nativeState>;

export const nativeStatus = { input: z.strictObject({}), output: nativeState };
/** Builds it again, whatever went wrong the last time. */
export const nativeAgain = { input: z.strictObject({}), output: z.object({}) };
/** The channel for the news. */
export const NATIVE = "native";
