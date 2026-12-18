import {createHash, timingSafeEqual} from "node:crypto";
import {getFirestore} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";

/**
 * Access codes decide who may use OpenAI. Everyone else stays on their own device.
 *
 * One master code is kept as the Firebase secret `ACCESS_CODE`, never in this repo. Change it with
 * `firebase functions:secrets:set ACCESS_CODE` and deploy again.
 *
 * Further codes can be handed out one person at a time. Each such code is a document in the `accessCodes` collection whose ID is the code itself, for example
 * `accessCodes/K7QM-2XRD-9PHT`. Add one in the Firebase console (or with `npm run new-code`) and send it to
 * someone; delete the document, or set `enabled` to false, to take it back. Other fields are yours to use,
 * such as a `name` to remember who has it.
 */

/** What someone pasted, tidied into the form codes are stored in. Undefined when it can't be a code. */
export function normalizeCode(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const code = value.trim().toUpperCase();
  // Long enough that guessing is hopeless, and nothing that could reach another document.
  return /^[A-Z0-9][A-Z0-9-]{7,39}$/.test(code) ? code : undefined;
}

/** Compares without giving away, by how long it takes, how much of a guess was right. */
export function matches(code: string, master: string | undefined): boolean {
  const expected = normalizeCode(master);
  if (!expected) return false;
  const digest = (text: string) => createHash("sha256").update(text).digest();
  return timingSafeEqual(digest(code), digest(expected));
}

export async function hasAccess(value: unknown, master?: string): Promise<boolean> {
  const code = normalizeCode(value);
  if (!code) return false;
  if (matches(code, master)) return true;
  const snapshot = await getFirestore().doc(`accessCodes/${code}`).get();
  return snapshot.exists && snapshot.get("enabled") !== false;
}

/** The code the app sent along with a request, if any. */
export function codeIn(data: unknown): unknown {
  return typeof data === "object" && data !== null ? (data as Record<string, unknown>).code : undefined;
}

export async function requireAccess(data: unknown, master?: string): Promise<void> {
  if (await hasAccess(codeIn(data), master)) return;
  throw new HttpsError("permission-denied", "OpenAI needs an access code.", {reason: "locked"});
}
