/** Colours and links for a terminal. */
const PAINT = /\x1b\[[0-9;]*m|\x1b\]8;;.*?(?:\x1b\\|\x07)/g;
/** What says only that something before it went wrong. */
const ECHO = /^(Build failed$|\S+ .*failed with a nonzero exit code|linker command failed)/;
const MOST = 10, TAIL = 6000, WORDS = 200;

/** The errors in what a build has printed, each once: those that point into a file first. The compiler prints every one twice and its own call, pages long, between them. */
function errorsOf(text: string) {
  const found = new Map<string, { line: string; placed: boolean }>();
  for (const line of text.split("\n")) {
    const [, place, what] = /^(?:(\S.*?): )?error: (.+)$/.exec(line.trimEnd()) ?? [];
    if (!what || ECHO.test(what) || found.has(what)) continue;
    found.set(what, { line: `${place ? place.replace(/^.*\/(?=Sources\/)/, "") + ": " : ""}${what}`, placed: /:\d+:\d+$/.test(place ?? "") });
  }
  return [...found].map(([what, more]) => ({ what, ...more })).sort((a, b) => Number(b.placed) - Number(a.placed)).slice(0, MOST);
}

/** A build that failed: in a few words for the status, and for the log with the errors above the end of the output. */
export function failureOf(output: string) {
  const text = output.replace(PAINT, ""), errors = errorsOf(text), first = errors[0]?.what;
  return {
    words: first ? `Psst could not be built: ${first.length > WORDS ? first.slice(0, WORDS).trimEnd() + "…" : first.replace(/\.?$/, ".")}` : "Psst could not be built.",
    log: [...(errors.length ? [...errors.map(({ line }) => line), ""] : []), text.slice(-TAIL)].join("\n"),
  };
}
