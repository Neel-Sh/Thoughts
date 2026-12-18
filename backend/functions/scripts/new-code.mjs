// Makes an access code that unlocks OpenAI for one person: `npm run new-code -- "Sam"`.
// Saves it to Firestore when this machine is signed in (`gcloud auth application-default login`).
// Otherwise it prints the code so you can add it in the Firebase console yourself.
import {randomInt} from "node:crypto";
import {readFileSync} from "node:fs";
import {initializeApp} from "firebase-admin/app";
import {getFirestore} from "firebase-admin/firestore";

// No 0, O, 1 or I, so a code survives being read aloud or typed by hand.
const letters = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const group = () => Array.from({length: 4}, () => letters[randomInt(letters.length)]).join("");
const code = [group(), group(), group()].join("-");
const name = process.argv[2] ?? "";

const firebaserc = new URL("../../../.firebaserc", import.meta.url);
const projectId = JSON.parse(readFileSync(firebaserc, "utf8")).projects.default;

try {
  initializeApp({projectId});
  await getFirestore().doc(`accessCodes/${code}`).create({name, enabled: true, createdAt: new Date()});
  console.log(`${code}\nSaved to ${projectId}${name ? ` for ${name}` : ""}. Send it to them; delete the document to take it back.`);
} catch {
  console.log(`${code}\nCouldn't save it from here. In the Firebase console, open Firestore, add a document to the`);
  console.log(`"accessCodes" collection with this code as its ID${name ? ` and a "name" field of "${name}"` : ""}.`);
}
