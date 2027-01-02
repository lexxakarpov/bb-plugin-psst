import { useRealtime } from "@get-bb/plugin-sdk/app";
import { useCallback, useEffect, useRef } from "react";
import { GO, going } from "./lib/open.ts";

/** So long a window may take to come to the front, and so long it is waited for the one that has the keyboard. */
const PATIENCE = 6000, MOMENT = 700;

/**
 * Psst wants a page of bb that is no thread, and brings bb to the front. bb follows the links of a plugin by itself. One window goes
 * there: the one that is looked at. A window behind others counts as hidden, and hears this before it is in front, so it waits.
 */
export function Ways() {
  const link = useRef<HTMLAnchorElement>(null), way = useRef<{ href: string; until: number } | null>(null), others = useRef<BroadcastChannel>(null);
  const go = useCallback((anyhow: boolean) => {
    if (!way.current || !link.current || document.hidden || !(anyhow || document.hasFocus())) return;
    const { href, until } = way.current;
    way.current = null;
    if (Date.now() > until) return;
    others.current?.postMessage("gone");
    link.current.href = href;
    link.current.click();
  }, []);
  useRealtime(GO, (told) => {
    const asked = going.safeParse(told);
    if (!asked.success) return;
    way.current = { href: asked.data.href, until: Date.now() + PATIENCE };
    go(false);
    // The keyboard may be in a page that is open inside bb, and then no window has it.
    setTimeout(() => go(true), MOMENT);
  });
  useEffect(() => {
    const channel = (others.current = new BroadcastChannel("psst-go")), look = () => go(false), late = () => void setTimeout(() => go(true), MOMENT);
    channel.onmessage = () => void (way.current = null);
    window.addEventListener("focus", look);
    document.addEventListener("visibilitychange", late);
    return () => {
      channel.close();
      window.removeEventListener("focus", look);
      document.removeEventListener("visibilitychange", late);
    };
  }, [go]);
  return <a ref={link} hidden />;
}
