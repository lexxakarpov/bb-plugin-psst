import { experimental_defineHostEntry } from "@get-bb/plugin-sdk/host";
import { setTimeout as delay } from "node:timers/promises";
import { farContract, farSignals } from "./lib/far-contract.ts";
import { FarMac } from "./lib/far-mac.ts";
import { pictureInLog } from "./lib/seen.ts";

// Runs on every machine that is connected to bb, if the server asks it to: on the Macs for the app, and on all of them for
// the pictures in the logs there.
let mac: FarMac | undefined;

export default experimental_defineHostEntry({
  contract: farContract,
  experimental_signals: farSignals,
  handlers: {
    keep: (wish, context) => (mac ??= new FarMac(context)).keep(wish, context),
    leave: async () => {
      await mac?.leave();
      return {};
    },
    control: async ({ action }) => {
      if (!mac) throw new Error("Psst is not on this Mac");
      // Starting takes a moment, and building takes minutes.
      await Promise.race([mac.native.control(action).catch(() => {}), delay(3000)]);
      return { now: mac.native.state };
    },
    tell: ({ revision, command }) => {
      mac?.bridge.here(revision);
      return { heard: command ? (mac?.bridge.command(command) ?? false) : false };
    },
    answer: (answer) => {
      mac?.bridge.answer(answer);
      return {};
    },
    seen: async ({ session, path, at }) => {
      const picture = await pictureInLog(session, path, at);
      return picture && { data: picture.data, mimeType: picture.mimeType };
    },
  },
  dispose: () => mac?.close(),
});
