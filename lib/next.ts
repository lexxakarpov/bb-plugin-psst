import { z } from "zod";

/** Which active thread comes next: asked by bb's window. */
export const nextThread = {
  input: z.strictObject({ from: z.string().trim().min(1).max(256).nullable(), by: z.literal([1, -1]) }),
  output: z.object({ threadId: z.string().nullable() }),
};
