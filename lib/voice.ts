import type { BbPluginApi } from "@get-bb/plugin-sdk";

const BB_CLOUD = "bb-ai";

/**
 * Speech to text by the voice service chosen in bb, the one behind bb's own microphone button.
 *
 * The helper asks two or three times a second while someone is speaking and keeps the sound, so it also decides when to
 * try again.
 */
export class Speech {
  /** Display name of the service in charge, null when bb has none. */
  service: string | null = null;
  /** It allows only so many questions a minute, and so much speech a day. */
  sparing = false;
  lastError: string | null = null;
  private readonly bb: BbPluginApi;

  constructor(bb: BbPluginApi) {
    this.bb = bb;
  }

  /** Follows the choice made in bb. */
  async refresh() {
    try {
      const { selections, services } = await this.bb.sdk.system.aiServices();
      const able = services.filter((service) => service.tasks.includes("voice"));
      const choice = selections.voice;
      const chosen =
        choice.mode === "service"
          ? able.find((service) => service.pluginId === choice.pluginId && service.id === choice.serviceId)
          : choice.mode === "automatic"
            ? able
                .filter((service) => service.automaticRank !== null && service.status.ready)
                .sort((a, b) => a.automaticRank! - b.automaticRank!)[0]
            : undefined;
      this.service = chosen?.status.ready ? chosen.displayName : null;
      this.sparing = chosen?.pluginId === BB_CLOUD;
    } catch (error) {
      this.service = null;
      this.lastError = error instanceof Error ? error.message : String(error);
    }
    return this.service;
  }

  /** `m4a` is an M4A file with about that many `seconds` of sound: a longer one may take longer. */
  async transcribe(m4a: ArrayBuffer, seconds: number, signal: AbortSignal): Promise<string> {
    // Codex tells the format by the name of the file and fails without one.
    const file = new File([m4a], "dictation.m4a", { type: "audio/mp4" });
    const limit = AbortSignal.timeout(Math.ceil(5_000 + seconds * 100));
    try {
      const { text } = await this.bb.sdk.system.transcribeVoice({ file, signal: AbortSignal.any([signal, limit]) });
      this.lastError = null;
      return text.trim();
    } catch (error) {
      if (signal.aborted) throw error;
      const name = await this.refresh();
      const reason = limit.aborted ? "did not answer in time" : error instanceof Error ? error.message : String(error);
      const message = name ? `${name}: ${reason}`.slice(0, 300) : "Voice is off in bb.";
      if (message !== this.lastError) this.bb.log.warn("voice " + message);
      this.lastError = message;
      throw new Error(message);
    }
  }
}
