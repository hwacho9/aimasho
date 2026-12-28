import { getFirestore, type Transaction } from "firebase-admin/firestore";
import { DiaryError, hash } from "./domain.js";

// Set before the first removal. A write transaction racing this marker must
// either commit before cleanup starts, or re-read the marker and abort.
export const deletionRef = (uid: string) => getFirestore().collection("sharedDiaryDeletions").doc(hash(uid));

export async function assertActive(tx: Transaction, uid: string) {
  if ((await tx.get(deletionRef(uid))).exists) throw new DiaryError(403, "forbidden");
}
