import { z } from "zod";

/** How Psst.app is doing on a Mac. */
export const nativeState = z.object({
  /** `waiting`: nothing is wrong, but it cannot run there now, and `problem` says why. */
  state: z.enum(["off", "building", "running", "failed", "waiting"]),
  /** There was no Psst on this Mac before, so nobody knows yet where to look for it. */
  first: z.boolean(),
  problem: z.string().nullable(),
  pid: z.number().nullable(),
});
export type NativeState = z.infer<typeof nativeState>;

const mac = nativeState.extend({
  id: z.string(),
  name: z.string(),
  /** The user wants it there. */
  on: z.boolean(),
});
export type MacState = z.infer<typeof mac>;
/** A Mac the user can choose. `away`: it is not connected now, and Psst comes when it is. */
const choice = z.object({ id: z.string(), hostId: z.string(), name: z.string(), away: z.boolean() });
export type Choice = z.infer<typeof choice>;
/**
 * Asked by bb's window, and told to it whenever that changes. `problem`: no Mac is connected. `ask`: there are several,
 * and nobody has said yet which of them are to have Psst.
 */
export const macs = z.object({
  macs: z.array(mac),
  problem: z.string().nullable(),
  ask: z.array(choice).nullable(),
  /** Offer setup only while waiting for the first Mac, never when a known one sleeps. */
  needsMac: z.boolean(),
});
export type Macs = z.infer<typeof macs>;

export const nativeStatus = { input: z.strictObject({}), output: macs };
/** Builds it again, whatever went wrong the last time. */
export const nativeAgain = { input: z.strictObject({ id: z.string() }), output: z.object({}) };
/** Switches it on or off on one of the Macs. */
export const nativeTurn = { input: z.strictObject({ id: z.string(), on: z.boolean() }), output: z.object({}) };
/** The answer to `ask`. */
export const nativeChoose = { input: z.strictObject({ ids: z.array(z.string()).min(1) }), output: z.object({}) };
/** The channel for the news. */
export const NATIVE = "native";
