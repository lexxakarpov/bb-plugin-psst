import { z } from "zod";

/** Which thread ⌥↓ or ⌥↑ leads to: asked by the island over HTTP and by bb's window over RPC. */
export const nextThread = {
  input: z.strictObject({ from: z.string().trim().min(1).max(256).nullable(), by: z.literal([1, -1]) }),
  output: z.object({ threadId: z.string().nullable() }),
};
