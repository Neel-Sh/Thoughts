import {HttpsError} from "firebase-functions/v2/https";

export interface Turn {
  isFromUser: boolean;
  text: string;
}

export interface NoteExcerpt {
  number: number;
  title: string;
  body: string;
  date: string;
  mood?: string;
}

export type AssistantRequest =
  | {kind: "ask"; question: string; history: Turn[]; notes: NoteExcerpt[]; today: string; isSpoken: boolean}
  | {kind: "tidy"; transcript: string};

const limits = {question: 4_000, transcript: 100_000, turns: 12, notes: 20, total: 400_000};

/** Checks everything the app sends. The prompts live on the server, so this can't be used as an open AI proxy. */
export function parseRequest(data: unknown): AssistantRequest {
  const body = object(data);
  if (body.kind === "tidy") {
    return {kind: "tidy", transcript: text(body.transcript, limits.transcript)};
  }
  if (body.kind !== "ask") throw invalid();

  const history = list(body.history, limits.turns).map((item) => {
    const turn = object(item);
    return {isFromUser: turn.isFromUser === true, text: text(turn.text, limits.total)};
  });
  const notes = list(body.notes, limits.notes).map((item) => {
    const note = object(item);
    if (typeof note.number !== "number") throw invalid();
    return {
      number: note.number,
      title: text(note.title, 1_000, true),
      body: text(note.body, limits.total, true),
      date: text(note.date, 100),
      ...(typeof note.mood === "string" ? {mood: text(note.mood, 40)} : {}),
    };
  });
  const size = [...history.map((turn) => turn.text), ...notes.map((note) => note.body)]
    .reduce((sum, value) => sum + value.length, 0);
  if (size > limits.total) {
    throw new HttpsError("invalid-argument", "These notes are too long to send together.", {reason: "too-long"});
  }
  return {
    kind: "ask",
    question: text(body.question, limits.question),
    history,
    notes,
    today: text(body.today, 100),
    isSpoken: body.isSpoken === true,
  };
}

function invalid(): HttpsError {
  return new HttpsError("invalid-argument", "The request wasn't understood.");
}

function object(value: unknown): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) throw invalid();
  return value as Record<string, unknown>;
}

function list(value: unknown, maximum: number): unknown[] {
  if (!Array.isArray(value) || value.length > maximum) throw invalid();
  return value;
}

function text(value: unknown, maximum: number, canBeEmpty = false): string {
  if (typeof value !== "string" || value.length > maximum || (!canBeEmpty && value.trim() === "")) throw invalid();
  return value;
}
