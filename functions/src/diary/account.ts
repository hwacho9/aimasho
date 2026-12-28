import { getAuth, type DecodedIdToken } from "firebase-admin/auth";
import {
  FieldPath, FieldValue, getFirestore, Timestamp, type DocumentReference, type Query, type Transaction,
} from "firebase-admin/firestore";
import { onRequest } from "firebase-functions/v2/https";
import { deletionRef } from "./accountGuard.js";
import { DiaryError, hash, prunePhotoOrder, type Snapshot, type StoredAlbum } from "./domain.js";
import { saveHistory } from "./history.js";
import { activeInvitations, invitationRecord, type InvitationRecord } from "./invitations.js";
import { eraseModeration } from "./moderation.js";

type DeletionAction = "checkDeletion" | "deleteAccount";
const sharedAccount = () => new DiaryError(409, "shared-account");

export function validateDeletionRequest(body: unknown): DeletionAction {
  if (!body || typeof body !== "object" || Object.keys(body).length !== 1 ||
      !("action" in body) || (body.action !== "deleteAccount" && body.action !== "checkDeletion")) {
    throw new DiaryError(400, "invalid");
  }
  return body.action;
}

// A token issued before a guest linked their account may still say "anonymous".
// Check the current provider list as well. Refreshing an ID token does not
// advance auth_time; a linked user must have actually signed in again.
export function requireDeletionAuth(provider: string, authTime: number, linked: boolean, now: number) {
  if (provider === "anonymous" && !linked) return;
  if (provider !== "apple.com" || !Number.isSafeInteger(authTime) || authTime > now + 60 || now - authTime > 300) {
    throw new DiaryError(401, "recent-login-required");
  }
}

async function authenticatedCaller(action: DeletionAction, header?: string) {
  const token = header?.match(/^Bearer (\S+)$/i)?.[1];
  if (!token) throw new DiaryError(401, "unauthenticated");
  const auth = getAuth();
  const receipt = hash(token);
  let decoded: DecodedIdToken;
  try {
    decoded = await auth.verifyIdToken(token, true);
    const current = await auth.getUser(decoded.uid);
    if (current.providerData.some(provider => provider.providerId !== "apple.com")) throw sharedAccount();
    requireDeletionAuth(decoded.firebase.sign_in_provider, decoded.auth_time, current.providerData.length > 0,
      Math.floor(Date.now() / 1000));
  } catch (err) {
    if (err instanceof DiaryError) throw err;
    if (action === "deleteAccount" && err instanceof Error && "code" in err &&
        (err.code === "auth/user-not-found" || err.code === "auth/id-token-expired")) {
      // Only an exact replay may acknowledge a lost response. The receipt is
      // written before Auth deletion. Expiry alone cannot prove it succeeded.
      const prior = await getFirestore().collection("sharedDiaryDeletions").where("receipt", "==", receipt).limit(1).get();
      const guard = prior.docs[0];
      if (guard?.get("expiresAt")) return;
      if (guard && err.code === "auth/user-not-found") {
        await complete(guard.ref, receipt);
        return;
      }
    }
    throw new DiaryError(401, "unauthenticated");
  }
  return { uid: decoded.uid, receipt };
}

// Firebase Auth is shared with the meetup service. DiaryRoll writes only
// diaryBookIDs in users/{uid}. A guest can join a meetup without ever saving
// a profile, so also check the server-managed group memberships and devices.
// Fail closed if either collection-group index is unavailable.
async function requireDiaryOnly(tx: Transaction, uid: string) {
  const db = getFirestore();
  const user = db.collection("users").doc(uid);
  const [profile, devices, relationships, participants, members] = await Promise.all([
    tx.get(user),
    tx.get(user.collection("devices").select().limit(1)),
    tx.get(user.collection("relationships").select().limit(1)),
    tx.get(db.collectionGroup("participants").where("uid", "==", uid).select().limit(1)),
    tx.get(db.collectionGroup("members").where("uid", "==", uid).select().limit(1)),
  ]);
  if (["accountType", "uid", "defaultOrigin", "displayName"].some(field => profile.get(field) !== undefined) ||
      !devices.empty || !relationships.empty || !participants.empty || !members.empty) throw sharedAccount();
}

// New writes maintain these two indexes. Old guest memberships aren't in
// users/{uid}, and Firestore cannot query a single property of an array of
// objects. Backfill once per project, preserving the cursor atomically with
// each page so a retry never needs to restart a collection scan.
async function indexLegacyRecords(books: boolean) {
  const db = getFirestore();
  const kind = books ? "sharedDiaries" : "sharedDiaryHistory";
  const field = books ? "memberHashes" : "personHashes";
  const progress = db.collection("sharedDiaryMaintenance").doc(kind + "-v1");
  const records = db.collection(kind).orderBy(FieldPath.documentId())
    .select(field, books ? "members" : "items").limit(20);
  const advance = () => db.runTransaction(async tx => {
    const state = await tx.get(progress);
    if (state.get("complete")) return false;
    const after = state.get("after");
    const page = await tx.get(after ? records.startAfter(after) : records);
    for (const doc of page.docs) {
      if (doc.get(field)) continue;
      const keys = books ? (doc.get("members") as Snapshot["members"]).map(m => hash(m.uid))
        : (doc.get("items") as { personHash: string }[]).map(item => item.personHash);
      tx.update(doc.ref, { [field]: [...new Set(keys)] });
    }
    const complete = page.size < 20;
    tx.set(progress, complete ? { complete } : { after: page.docs.at(-1)!.id });
    return !complete;
  });
  while (await advance()) { /* Continue from the committed cursor. */ }
}

// Every successful visit removes a document from the query. Read only IDs
// outside transactions, and never download image contents during erasure.
async function drain(query: Query, visit?: (ref: DocumentReference) => Promise<void>) {
  const page = query.select().limit(visit ? 4 : 8);
  for (;;) {
    const { docs } = await page.get();
    if (!docs.length) return;
    if (visit) {
      await Promise.all(docs.map(doc => visit(doc.ref)));
    } else {
      const batch = getFirestore().batch();
      for (const doc of docs) batch.delete(doc.ref);
      await batch.commit();
    }
  }
}

// A transaction can delete only a bounded number of 700KB image documents.
// Retain membership until the last batch so a failure always leaves a
// discoverable album. Collaborative titles, page places and stickers have
// no individual author. Other people's images and notes remain theirs.
export function withdrawMember(book: Snapshot, uid: string) {
  if (book.owner === uid || !book.members.some(m => m.uid === uid)) throw new DiaryError(403, "forbidden");
  const photos = book.photos.filter(p => p.uid === uid).slice(0, 8);
  for (const photo of photos) prunePhotoOrder(book, photo);
  const removed = new Set(photos.map(photo => photo.id));
  book.photos = book.photos.filter(photo => !removed.has(photo.id));
  for (const scene of book.scenes) scene.notes = scene.notes.filter(note => note.uid !== uid);
  book.scenes = book.scenes.filter(s => s.title || s.notes.length || s.stickers.length || s.photoOrder || s.pagePlaces);
  if (!book.photos.some(p => p.uid === uid)) book.members = book.members.filter(m => m.uid !== uid);
  book.revision++;
  return [...removed];
}

async function retireOwnedBook(tx: Transaction, ref: DocumentReference, book: Snapshot) {
  const db = getFirestore();
  const peers = book.members.filter(m => m.uid !== book.owner && /^[A-Za-z0-9_-]{1,128}$/.test(m.uid))
    .map(m => db.collection("users").doc(m.uid));
  if (peers.length) {
    const profiles = await tx.getAll(...peers, { fieldMask: ["diaryBookIDs"] });
    for (const profile of profiles) {
      const ids = profile.get("diaryBookIDs");
      if (Array.isArray(ids) && ids.includes(ref.id)) tx.update(profile.ref, { diaryBookIDs: FieldValue.arrayRemove(ref.id) });
    }
  }
  tx.delete(db.collection("sharedDiaryRequests").doc(ref.id));
  tx.set(ref, { deleted: true, memberHashes: book.members.map(m => hash(m.uid)), ownerHash: hash(book.owner) });
}

async function eraseMembership(ref: DocumentReference, uid: string) {
  const db = getFirestore();
  const key = hash(uid);
  const images = ref.collection("images");
  await drain(images.where("deletedBy", "==", uid));
  const deleted = await db.runTransaction(async tx => {
    const book = (await tx.get(ref)).data() as StoredAlbum | undefined;
    if (!book) return false;
    if ("deleted" in book) return true;
    if (book.owner === uid) {
      await retireOwnedBook(tx, ref, book);
      return true;
    }
    if (!book.members.some(m => m.uid === uid)) return false;
    for (const id of withdrawMember(book, uid)) tx.delete(images.doc(id));
    tx.set(ref, { ...book, memberHashes: book.members.map(m => hash(m.uid)) });
    return false;
  });
  if (!deleted) return;
  // The marker has already closed every access path. Keep just the remaining
  // peers' hashes for the 410 response that evicts their offline copies.
  await Promise.all([
    drain(images),
    drain(db.collection("sharedDiaryInvites").where("id", "==", ref.id)),
    drain(db.collection("sharedDiaryActivity").where("diaryID", "==", ref.id)),
  ]);
  await db.runTransaction(async tx => {
    const book = await tx.get(ref);
    if (book.get("deleted")) tx.update(ref, { memberHashes: FieldValue.arrayRemove(key),
      ...(book.get("ownerHash") === key ? { ownerHash: "" } : {}) });
  });
}

async function eraseAssociations(uid: string, receipt: string) {
  const db = getFirestore();
  const key = hash(uid);
  const invites = db.collection("sharedDiaryInvites");
  const history = db.collection("sharedDiaryHistory");
  const jobs = db.collection("sharedDiaryActivity");
  await Promise.all([
    drain(invites.where("issuer", "==", uid)),
    drain(invites.where("acceptedBy", "==", uid)),
    drain(db.collection("sharedDiaryRequests").where("recipients", "array-contains", uid), ref =>
      db.runTransaction(async tx => {
        const waiting = activeInvitations((await tx.get(ref)).data() as InvitationRecord | undefined);
        waiting.delete(uid);
        if (waiting.size) tx.set(ref, invitationRecord(waiting));
        else tx.delete(ref);
      })),
    drain(history.where("personHashes", "array-contains", key), ref =>
      db.runTransaction(async tx => {
        const items = ((await tx.get(ref)).get("items") ?? []) as Parameters<typeof saveHistory>[2];
        saveHistory(tx, ref, items.filter(item => item.personHash !== key));
      })),
    drain(jobs.where("actorHash", "==", key)),
    drain(jobs.where("recipients", "array-contains", key), ref =>
      db.runTransaction(async tx => {
        const doc = await tx.get(ref);
        if (!doc.exists) return;
        const recipients = (doc.get("recipients") as string[]).filter(person => person !== key);
        if (recipients.length) tx.update(ref, { recipients });
        else tx.delete(ref);
      })),
    eraseModeration(uid),
  ]);
  await drain(db.collection("sharedDiaryDevices").where("owner", "==", key), ref =>
    db.runTransaction(async tx => {
      // A device may already have registered to a different account.
      if ((await tx.get(ref)).get("owner") === key) tx.delete(ref);
    }));
  await db.runTransaction(async tx => {
    const profile = await tx.get(db.collection("users").doc(uid));
    if (profile.exists) {
      // The earlier meetup service also owns fields on this document.
      if (Object.keys(profile.data()!).every(field => field === "diaryBookIDs")) tx.delete(profile.ref);
      else if (profile.get("diaryBookIDs") !== undefined) tx.update(profile.ref, { diaryBookIDs: FieldValue.delete() });
    }
    for (const name of ["sharedDiaryHistory", "sharedDiaryQuotas", "sharedDiaryAvatars"]) {
      tx.delete(db.collection(name).doc(key));
    }
    tx.set(deletionRef(uid), { receipt });
  });
}

async function complete(ref: DocumentReference, receipt: string) {
  // Outlive issued ID tokens and in-flight requests, then expire via Firestore
  // TTL. An interrupted cleanup has no expiry and can be resumed safely.
  await ref.set({ receipt, expiresAt: Timestamp.fromMillis(Date.now() + 2 * 3600_000) });
}

async function eraseAccount(uid: string, receipt: string) {
  const db = getFirestore();
  const guard = deletionRef(uid);
  const done = await db.runTransaction(async tx => {
    const state = await tx.get(guard);
    // A client may skip preflight or the account may have changed since it ran.
    await requireDiaryOnly(tx, uid);
    if (!state.exists) tx.create(guard, { startedAt: Timestamp.now() });
    return Boolean(state.get("expiresAt"));
  });
  if (done) return;
  await Promise.all([indexLegacyRecords(true), indexLegacyRecords(false)]);
  await drain(db.collection("sharedDiaries").where("memberHashes", "array-contains", hash(uid)),
    ref => eraseMembership(ref, uid));
  await eraseAssociations(uid, receipt);
  try { await getAuth().deleteUser(uid); }
  catch (err) {
    if (!(err instanceof Error && "code" in err && err.code === "auth/user-not-found")) throw err;
  }
  await complete(guard, receipt);
}

export const deleteDiaryAccount = onRequest(
  { region: "asia-northeast1", maxInstances: 5, concurrency: 8, timeoutSeconds: 540, cors: false },
  async (request, response) => {
    response.set("Cache-Control", "private, no-store");
    try {
      if (request.method !== "POST") throw new DiaryError(405, "method");
      if (!request.is("application/json")) throw new DiaryError(415, "content-type");
      if (request.rawBody.length > 1024) throw new DiaryError(413, "too-large");
      const action = validateDeletionRequest(request.body);
      const account = await authenticatedCaller(action, request.get("authorization"));
      if (action === "checkDeletion") {
        if (!account) throw new DiaryError(401, "unauthenticated");
        await getFirestore().runTransaction(tx => requireDiaryOnly(tx, account.uid), { readOnly: true });
        response.json({ allowed: true });
        return;
      }
      if (account) await eraseAccount(account.uid, account.receipt);
      response.json({ deleted: true });
    } catch (err) {
      if (err instanceof DiaryError) response.status(err.status).json({ error: err.message });
      else response.status(503).json({ error: "unavailable" });
    }
  },
);
