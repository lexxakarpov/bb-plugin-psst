export type HelperCommand =
  | { action: "open" }
  | { action: "close" }
  | { action: "toggle" }
  | { action: "listen" }
  | { action: "say"; text: string; send: boolean };

const BEAT = 15_000;
const text = new TextEncoder();
type Line = WritableStreamDefaultWriter<Uint8Array>;

/** Tells the app that something has changed, or what it should do: an answer to one of its requests that never ends. */
export class News {
  /** Another number after every change. */
  revision = Date.now();
  private on = true;
  private readonly lines = new Set<Line>();
  private readonly followers: (() => void)[] = [];
  private beat?: NodeJS.Timeout;

  open() {
    this.on = true;
  }
  /** Nobody hears anything any more. */
  close() {
    this.on = false;
    for (const line of this.lines) this.hangUp(line);
  }
  /** Something has changed. */
  bump() {
    if (!this.on) return;
    this.revision++;
    this.send(`data: ${JSON.stringify({ revision: this.revision })}\n\n`);
    for (const follower of this.followers) follower();
  }
  /** The same for those who are no app on this Mac. */
  follow(follower: () => void) {
    this.followers.push(follower);
  }
  /** Whether there is an app to hear it. */
  command(command: HelperCommand) {
    this.send(`data: ${JSON.stringify({ command })}\n\n`);
    return this.lines.size > 0;
  }

  /** What an app hears from now on, first of all how things stand. It ends with the signal. */
  listen(signal: AbortSignal) {
    const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>(), line = writable.getWriter();
    if (this.on && !signal.aborted) {
      this.lines.add(line);
      // A line without a word would be taken for a dead one.
      this.beat ??= setInterval(() => this.send(": beat\n\n"), BEAT);
      line.closed.catch(() => this.hangUp(line));
      signal.addEventListener("abort", () => this.hangUp(line), { once: true });
      this.send(`data: ${JSON.stringify({ revision: this.revision })}\n\n`, [line]);
    } else this.hangUp(line);
    return new Response(readable, { headers: { "cache-control": "no-store", "content-type": "text/event-stream" } });
  }
  private send(words: string, lines: Iterable<Line> = this.lines) {
    const bytes = text.encode(words);
    for (const line of lines) line.write(bytes).catch(() => this.hangUp(line));
  }
  private hangUp(line: Line) {
    this.lines.delete(line);
    if (!this.lines.size) {
      clearInterval(this.beat);
      this.beat = undefined;
    }
    line.close().catch(() => {});
  }
}
