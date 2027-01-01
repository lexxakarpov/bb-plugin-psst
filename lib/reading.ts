import type { Route } from "bb-plugin-quiet-input/core";
import type { Router } from "bb-plugin-quiet-input/server";
import { mentionedThreads, threadTags } from "./mentions.ts";

/**
 * The model that reads the words sees a tag as it is written, and may name only a part of it: `thr_…` for `@thread:thr_…`.
 * Here it gets the whole tag back. Otherwise it would pass for a title that no thread has.
 */
export function wholeTags(route: Route, text: string): Route {
  const tags = threadTags(text);
  if (!tags.size) return route;
  const whole = (name: string) => tags.get(/thr_\w+/.exec(name)?.[0] ?? "") ?? name;
  return {
    ...route,
    threadWords: route.threadWords && whole(route.threadWords),
    mentions: route.mentions.map((mention) => {
      const name = whole(mention.name);
      return { ...mention, name, words: mention.words.includes(name) ? mention.words : name };
    }),
  };
}

export async function readWords(router: Pick<Router, "route">, text: string, ...where: [inside?: Parameters<Router["route"]>[1], asked?: Parameters<Router["route"]>[2]]) {
  const answer = await router.route(text, ...where);
  return { ...answer, value: answer.value && wholeTags(answer.value, text) };
}

/** A thread with a tag is known, and nobody has to look for it. */
export async function findThreads(router: Pick<Router, "find">, text: string, wanted: Parameters<Router["find"]>[1], shown: string[] = []): ReturnType<Router["find"]> {
  const tagged = mentionedThreads(wanted.threadWords ?? "");
  return tagged.length ? { value: tagged, by: null, reason: null } : router.find(text, wanted, shown);
}
