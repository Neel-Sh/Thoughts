/**
 * The AI settings, kept in Firestore at `settings/ai` and edited in the Firebase console.
 * Changes reach the app without an update. Anything missing uses the defaults below.
 */
export interface AISettings {
  /** Who answers. `onDevice` sends nothing to the cloud. */
  assistant: "onDevice" | "openai";
  /** Who speaks in talk mode. `openai` is a live conversation that can act in the app; `apple` reads answers aloud. */
  voice: "apple" | "openai";
  voiceModel: string;
  /** One of OpenAI's voices. They recommend `marin` or `cedar`. */
  voiceName: string;
  model: string;
  effort: Effort;
  /** Spoken replies need to start quickly. */
  spokenEffort: Effort;
  /** Requests per day across everyone using the app, so a bug or abuse can't run up a bill. */
  dailyLimit: number;
  /** Spoken conversations per day. They cost far more than a written question, so they're counted separately. */
  dailyVoiceLimit: number;
}

export type Effort = "low" | "medium" | "high";

export const defaults: AISettings = {
  assistant: "openai",
  voice: "openai",
  voiceModel: "gpt-realtime-2.1",
  voiceName: "marin",
  model: "gpt-6-luna",
  effort: "medium",
  spokenEffort: "low",
  dailyLimit: 500,
  dailyVoiceLimit: 15,
};

const efforts: readonly Effort[] = ["low", "medium", "high"];

export function parseSettings(data: Record<string, unknown> | undefined): AISettings {
  const source = data ?? {};
  const effort = (value: unknown, fallback: Effort) => efforts.find((known) => known === value) ?? fallback;
  const name = (value: unknown, fallback: string) =>
    typeof value === "string" && value.trim() !== "" ? value.trim() : fallback;
  const limit = (value: unknown, fallback: number) =>
    typeof value === "number" && value >= 0 ? Math.floor(value) : fallback;
  return {
    // A value we don't recognize is taken as "off", never as permission to send notes out.
    assistant: source.assistant === undefined || source.assistant === "openai" ? "openai" : "onDevice",
    voice: source.voice === undefined || source.voice === "openai" ? "openai" : "apple",
    voiceModel: name(source.voiceModel, defaults.voiceModel),
    voiceName: name(source.voiceName, defaults.voiceName),
    model: name(source.model, defaults.model),
    effort: effort(source.effort, defaults.effort),
    spokenEffort: effort(source.spokenEffort, defaults.spokenEffort),
    dailyLimit: limit(source.dailyLimit, defaults.dailyLimit),
    dailyVoiceLimit: limit(source.dailyVoiceLimit, defaults.dailyVoiceLimit),
  };
}
