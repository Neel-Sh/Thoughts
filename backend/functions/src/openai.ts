import {HttpsError} from "firebase-functions/v2/https";
import OpenAI from "openai";
import type {Prompt} from "./prompts";
import type {Effort} from "./settings";

/** Streams a reply from OpenAI, passing on each piece of text, and returns the whole thing. */
export async function streamReply(
  client: OpenAI,
  options: {model: string; effort: Effort; prompt: Prompt; signal?: AbortSignal},
  onText: (text: string) => void,
): Promise<string> {
  const stream = await client.responses.create({
    model: options.model,
    instructions: options.prompt.system,
    input: options.prompt.messages,
    reasoning: {effort: options.effort},
    max_output_tokens: 16_000,
    // OpenAI keeps responses by default. These are private notes, so ask it not to.
    store: false,
    stream: true,
  }, {signal: options.signal});

  let reply = "";
  let isComplete = false;
  for await (const event of stream) {
    switch (event.type) {
    case "response.output_text.delta":
      reply += event.delta;
      onText(event.delta);
      break;
    case "response.refusal.delta":
      throw declined();
    case "response.incomplete":
      if (event.response.incomplete_details?.reason === "content_filter") throw declined();
      // Cut off at the length limit: what arrived is still worth showing.
      isComplete = true;
      break;
    case "response.completed":
      isComplete = true;
      break;
    case "response.failed":
    case "error":
      throw new HttpsError("internal", "Something went wrong.");
    }
  }
  if (!isComplete || reply === "") throw new HttpsError("internal", "Something went wrong.");
  return reply;
}

function declined(): HttpsError {
  return new HttpsError("failed-precondition", "The assistant declined to answer.", {reason: "declined"});
}

/** What the app may know about a failure. Details stay on the server. */
export function publicError(error: unknown): HttpsError {
  if (error instanceof HttpsError) return error;
  // No credit left is also a 429, but waiting a moment won't fix it.
  if (error instanceof OpenAI.APIError && error.code === "insufficient_quota") {
    return new HttpsError("internal", "Something went wrong.");
  }
  if (error instanceof OpenAI.RateLimitError || error instanceof OpenAI.InternalServerError
    || error instanceof OpenAI.APIConnectionError) {
    return new HttpsError("unavailable", "The assistant is busy.", {reason: "busy"});
  }
  return new HttpsError("internal", "Something went wrong.");
}

/** A short description that is safe to log: never the message, which could quote someone's notes. */
export function errorCode(error: unknown): string {
  if (error instanceof OpenAI.APIError) return `openai_${error.status ?? "connection"}_${error.code ?? "none"}`;
  return error instanceof HttpsError ? error.code : "unknown";
}
