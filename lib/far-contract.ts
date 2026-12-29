import { defineRpcContract, type ExperimentalHostSignals } from "@get-bb/plugin-sdk";
import { z } from "zod";
import { nativeState } from "./native-status.ts";
import type { HelperCommand } from "./revisions.ts";

// What the plugin on the server and its worker on a Mac elsewhere (far-mac.ts) say to each other. They speak through bb's
// own connection between the two machines, whichever way that goes, so the Mac needs no address of the server.

/** Of a request or an answer: bb takes 8 MB at once, and as text the bytes grow by a third. */
export const PART = 4 * 1024 * 1024;
const id = z.string().min(1).max(100);
/** Bytes on their way, in pieces. */
const piece = { id, at: z.number().int().nonnegative(), of: z.number().int().positive(), body: z.string() };

export const farContract = defineRpcContract({
  /**
   * Said again and again, for as long as Psst should be there. A Mac that does not hear it any more knows that the server
   * is out of reach. `files`: the sources of the app, if the Mac has asked for them.
   */
  keep: {
    input: z.strictObject({ print: z.string(), files: z.record(z.string(), z.string()).nullable(), revision: z.number() }),
    output: z.strictObject({ needs: z.boolean(), now: nativeState, pages: z.string() }),
  },
  /** Psst should not be there. */
  leave: { input: z.strictObject({}), output: z.strictObject({}) },
  control: { input: z.strictObject({ action: z.enum(["start", "restart", "rebuild"]) }), output: z.strictObject({ now: nativeState }) },
  /** Something has changed, or the user wants something of the window. `heard`: the app is there. */
  tell: {
    input: z.strictObject({ revision: z.number(), command: z.custom<HelperCommand>((value) => typeof value === "object").nullable() }),
    output: z.strictObject({ heard: z.boolean() }),
  },
  answer: { input: z.strictObject({ ...piece, status: z.number().int(), type: z.string() }), output: z.strictObject({}) },
  /** A picture from the log of a session on that machine (seen.ts). */
  seen: {
    input: z.strictObject({ session: z.string(), path: z.string(), at: z.number() }),
    output: z.strictObject({ data: z.string(), mimeType: z.string() }).nullable(),
    experimental_retryable: true,
  },
});

export const farSignals = {
  /** The app asks for something. `page`: it is a file that a page in the window needs, by its address in bb. */
  ask: { payload: z.strictObject({ ...piece, method: z.enum(["GET", "POST"]), url: z.string().startsWith("/").max(20_000), type: z.string().nullable(), page: z.boolean() }) },
  /** It does not wait for the answer any more. */
  drop: { payload: z.strictObject({ id }) },
  now: { payload: nativeState },
  log: { payload: z.strictObject({ message: z.string() }) },
} satisfies ExperimentalHostSignals;

export const cut = (bytes: Uint8Array) =>
  Array.from({ length: Math.max(1, Math.ceil(bytes.byteLength / PART)) }, (_, at) => Buffer.from(bytes.subarray(at * PART, (at + 1) * PART)).toString("base64"));

/** Puts the pieces together again, in whatever order they come. */
export class Pieces {
  private readonly parts: Buffer[] = [];
  private got = 0;
  /** All of it, with the last piece that was missing. */
  add({ at, of, body }: { at: number; of: number; body: string }): Buffer | null {
    if (at >= of || this.parts[at]) return null;
    this.parts[at] = Buffer.from(body, "base64");
    return ++this.got === of ? Buffer.concat(this.parts) : null;
  }
}
