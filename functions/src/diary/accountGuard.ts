import { getFirestore, type Transaction } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { DiaryError, hash } from "./domain.js";

// Set before the first removal. A write transaction racing this marker must
// either commit before cleanup starts, or re-read the marker and abort.
export const deletionRef = (uid: string) => getFirestore().collection("sharedDiaryDeletions").doc(hash(uid));

export async function assertActive(tx: Transaction, uid: string) {
  if ((await tx.get(deletionRef(uid))).exists) throw new DiaryError(403, "forbidden");
}

// Admin SDK writes bypass client rules. Read the same marker as eraseAccount
// in the transaction that creates the legacy records, including copied members.
export async function hasDeletionMarker(tx: Transaction, ...uids: [string, ...string[]]) {
  const refs = [...new Set(uids)].map(deletionRef);
  const markers = await tx.getAll(...refs);
  return markers.some(marker => marker.exists);
}

export async function assertLegacyAccountsActive(tx: Transaction, ...uids: [string, ...string[]]) {
  if (await hasDeletionMarker(tx, ...uids)) {
    throw new HttpsError("failed-precondition", "Account deletion prevents this operation.");
  }
}
