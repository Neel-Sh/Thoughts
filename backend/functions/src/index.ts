import {initializeApp} from "firebase-admin/app";
import {FieldValue, getFirestore} from "firebase-admin/firestore";
import {logger} from "firebase-functions";
import {defineSecret} from "firebase-functions/params";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import {setGlobalOptions} from "firebase-functions/v2/options";
import OpenAI from "openai";
import {codeIn, hasAccess, requireAccess} from "./access";
import {errorCode, publicError, streamReply} from "./openai";
import {makePrompt} from "./prompts";
import {parseRequest} from "./request";
import {parseSettings, type AISettings} from "./settings";
import {createVoiceSession, parseVoiceRequest} from "./voice";

initializeApp();
setGlobalOptions({region: "us-central1", maxInstances: 5});

const openAIAPIKey = defineSecret("OPENAI_API_KEY");
/** The master access code. See `access.ts`. */
const accessCode = defineSecret("ACCESS_CODE");

async function loadSettings(): Promise<AISettings> {
  const snapshot = await getFirestore().doc("settings/ai").get();
  return parseSettings(snapshot.data());
}

/**
 * What the app needs to know: who answers and who speaks. Models, limits and keys stay here.
 * Without a working access code the answer is always "this device".
 */
export const aiSettings = onCall({enforceAppCheck: true, secrets: [accessCode]}, async (request) => {
  if (!await hasAccess(codeIn(request.data), accessCode.value())) return {assistant: "onDevice", voice: "apple", unlocked: false};
  const {assistant, voice} = await loadSettings();
  return {assistant, voice, unlocked: true};
});

/** Answers a question about someone's notes, or tidies a spoken note. Nothing sent here is stored or logged. */
export const assistant = onCall(
  {enforceAppCheck: true, secrets: [openAIAPIKey, accessCode], timeoutSeconds: 180, memory: "512MiB"},
  async (request, response) => {
    const input = parseRequest(request.data);
    await requireAccess(request.data, accessCode.value());
    const settings = await loadSettings();
    if (settings.assistant !== "openai") {
      throw new HttpsError("failed-precondition", "Cloud answers are turned off.", {reason: "off"});
    }
    await countRequest("count", settings.dailyLimit);

    const isSpoken = input.kind === "ask" && input.isSpoken;
    const isQuick = isSpoken || input.kind === "tidy";
    try {
      const text = await streamReply(
        new OpenAI({apiKey: openAIAPIKey.value()}),
        {
          model: settings.model,
          effort: isQuick ? settings.spokenEffort : settings.effort,
          prompt: makePrompt(input),
          signal: response?.signal,
        },
        (piece) => { if (request.acceptsStreaming) void response?.sendChunk(piece); },
      );
      return {text};
    } catch (error) {
      // The code only: messages could quote someone's notes.
      logger.error("Assistant request failed", {kind: input.kind, code: errorCode(error)});
      throw publicError(error);
    }
  },
);

/**
 * Lets the app start a spoken conversation. It gets a secret that works for a minute and then talks to OpenAI
 * directly, so audio and notes never pass through here.
 */
export const voiceSession = onCall({enforceAppCheck: true, secrets: [openAIAPIKey, accessCode]}, async (request) => {
  const {today} = parseVoiceRequest(request.data);
  await requireAccess(request.data, accessCode.value());
  const settings = await loadSettings();
  if (settings.assistant !== "openai" || settings.voice !== "openai") {
    throw new HttpsError("failed-precondition", "Live voice is turned off.", {reason: "off"});
  }
  await countRequest("voiceCount", settings.dailyVoiceLimit);
  try {
    return await createVoiceSession(new OpenAI({apiKey: openAIAPIKey.value()}), settings, today);
  } catch (error) {
    logger.error("Voice session failed", {code: errorCode(error)});
    // A conversation that never started shouldn't use up one of the day's few.
    await uncountRequest("voiceCount").catch(() => undefined);
    throw publicError(error);
  }
});

async function countRequest(field: "count" | "voiceCount", limit: number): Promise<void> {
  const database = getFirestore();
  const today = database.doc(`usage/${new Date().toISOString().slice(0, 10)}`);
  await database.runTransaction(async (transaction) => {
    const count = (await transaction.get(today)).get(field) ?? 0;
    if (count >= limit) {
      throw new HttpsError("resource-exhausted", "Today's limit has been reached.", {reason: "limit"});
    }
    transaction.set(today, {[field]: FieldValue.increment(1)}, {merge: true});
  });
}

async function uncountRequest(field: "count" | "voiceCount"): Promise<void> {
  const today = getFirestore().doc(`usage/${new Date().toISOString().slice(0, 10)}`);
  await today.set({[field]: FieldValue.increment(-1)}, {merge: true});
}
