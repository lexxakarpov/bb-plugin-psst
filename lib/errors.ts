import { type BbPluginApi, experimental_BbHttpError as BbHttpError } from "@get-bb/plugin-sdk";

/** What went wrong, for a person: without the number of the answer, and with the names of threads instead of their ids. */
export function explain(error: unknown, fallback: string, title: (id: string) => string | undefined = () => undefined) {
  if (!(error instanceof Error)) return fallback;
  let text = error.message;
  if (error instanceof BbHttpError) {
    if (error.code === "thread_stop_unfinished") return "The agent has not stopped. Try again.";
    text = text.replace(`HTTP ${error.status}: `, "");
  }
  text = text.replace(/\bthr_[a-z0-9]+/g, (id) => {
    const name = title(id);
    return name ? `“${name}”` : id;
  });
  return text.slice(0, 400) || fallback;
}

/**
 * Stops the agent of a thread. bb looks at the thread once it is through with that, and calls it unfinished if an agent
 * works there. That may be the next one already, on a message sent meanwhile.
 */
export async function stopAgent(sdk: BbPluginApi["sdk"], threadId: string) {
  const pressed = Date.now();
  try {
    await sdk.threads.stop({ threadId });
  } catch (error) {
    if (!(error instanceof BbHttpError) || error.code !== "thread_stop_unfinished") throw error;
    const [last] = await sdk.threads.events
      .list({ threadId, types: ["system/thread/interrupted"], order: "desc", limit: 1 })
      .catch(() => []);
    if (!last || last.createdAt < pressed) throw error;
  }
}
