import assert from "node:assert/strict";
import { test } from "node:test";
import { Speech } from "../lib/voice.ts";

const cloud = { id: "bb", pluginId: "bb-ai", displayName: "bb cloud", tasks: ["thread-title", "voice"], automaticRank: 0, status: { ready: false, message: "off" } };
const codex = { id: "codex", pluginId: "provider-codex", displayName: "Codex", tasks: ["voice"], automaticRank: 1, status: { ready: true } };
const titles = { id: "titles", pluginId: "x", displayName: "Titles", tasks: ["thread-title"], automaticRank: 0, status: { ready: true } };

function setup(voice = { mode: "automatic" }, answer = async () => ({ text: " Hello. " })) {
  const bb = { calls: [], voice, services: [codex, cloud, titles], log: { warn() {} } };
  bb.sdk = { system: {
    aiServices: async () => ({ selections: { voice: bb.voice }, services: bb.services }),
    transcribeVoice: (args) => (bb.calls.push(args), answer(args)),
  } };
  return { bb, speech: new Speech(bb) };
}
const sound = new TextEncoder().encode("sound").buffer;
const never = new AbortController().signal;

test("the service is the one bb itself would use", async () => {
  const { bb, speech } = setup();
  assert.deepEqual([await speech.refresh(), speech.sparing], ["Codex", false]);
  bb.services = [codex, { ...cloud, status: { ready: true } }];
  assert.deepEqual([await speech.refresh(), speech.sparing], ["bb cloud", true], "bb cloud counts the questions");
  bb.voice = { mode: "service", pluginId: "provider-codex", serviceId: "codex" };
  assert.equal(await speech.refresh(), "Codex");
  bb.voice = { mode: "service", pluginId: "bb-ai", serviceId: "bb" };
  bb.services = [codex, cloud];
  assert.equal(await speech.refresh(), null, "a chosen service that is not ready is not replaced by another");
});

test("the recording goes to bb as a named M4A file", async () => {
  const { bb, speech } = setup();
  assert.equal(await speech.transcribe(sound, 2.3751, never), "Hello.");
  const { file } = bb.calls[0];
  assert.deepEqual([file.name, file.type, await file.text()], ["dictation.m4a", "audio/mp4", "sound"]);
});

test("a failure names the service, and the next answer clears it", async () => {
  let tries = 0;
  const { speech } = setup(undefined, async () => { if (!tries++) throw new Error("limit reached"); return { text: "" }; });
  await assert.rejects(speech.transcribe(sound, 2.3751, never), /Codex: limit reached/);
  assert.match(speech.lastError, /limit reached/);
  assert.equal(await speech.transcribe(sound, 2.3751, never), "", "silence is an answer");
  assert.equal(speech.lastError, null);
});

test("when voice was switched off in bb, that is the reason", async () => {
  const { bb, speech } = setup(undefined, async () => { throw new Error("no service"); });
  bb.voice = { mode: "off" };
  await assert.rejects(speech.transcribe(sound, 2.3751, never), /Voice is off/);
  assert.equal(speech.service, null);
});

test("a service that takes too long is given up", async (t) => {
  t.mock.method(AbortSignal, "timeout", () => AbortSignal.abort());
  const { speech } = setup(undefined, async ({ signal }) => { signal.throwIfAborted(); });
  await assert.rejects(speech.transcribe(sound, 2.3751, never), /Codex: did not answer in time/);
});

test("a dictation that was dropped is no failure of the service", async () => {
  const dropped = new AbortController();
  const { speech } = setup(undefined, async ({ signal }) => { dropped.abort(); signal.throwIfAborted(); });
  await assert.rejects(speech.transcribe(sound, 2.3751, dropped.signal));
  assert.equal(speech.lastError, null);
});
