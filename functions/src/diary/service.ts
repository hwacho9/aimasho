import { createHash, randomBytes } from "node:crypto";
import { getAuth } from "firebase-admin/auth";
import { getFirestore, Timestamp, type DocumentReference, type Transaction } from "firebase-admin/firestore";
import { onRequest } from "firebase-functions/v2/https";
import { command, DiaryError, editScene, requireMember, type Command, type Snapshot } from "./domain.js";

// These private top-level collections have no matching client Firestore rules.
// A book stores its entire revisioned manifest, never the JPEG bytes or invitation secret.
const hash = (value: string) => createHash("sha256").update(value).digest("hex");
const books = () => getFirestore().collection("sharedDiaries");
const invites = () => getFirestore().collection("sharedDiaryInvites");
const now = () => Math.floor(Date.now() / 1000);
const limit = () => new DiaryError(429, "limit");
const forbidden = () => new DiaryError(403, "forbidden");
const missing = () => new DiaryError(404, "not-found");
const invalidInvite = () => new DiaryError(410, "invalid-invite");

async function authenticate(header?: string) {
  const token = header?.match(/^Bearer (\S+)$/i)?.[1];
  if (token) {
    try { return (await getAuth().verifyIdToken(token, true)).uid; }
    catch { /* Do not expose token details or account state. */ }
  }
  throw new DiaryError(401, "unauthenticated");
}

// One rolling record per authenticated user limits writes even across Function instances.
async function checkQuota(uid: string, action: Command["action"]) {
  const ref = getFirestore().collection("sharedDiaryQuotas").doc(hash(uid));
  await getFirestore().runTransaction(async tx => {
    const minute = Math.floor(now() / 60);
    const data = (await tx.get(ref)).data();
    const counters = data?.minute === minute ? data : { minute };
    const count = (counters[action] ?? 0) + 1;
    const max = { invite: 20, create: 12, preview: 60, join: 30, add: 60, image: 240, remove: 240, edit: 120, retime: 120, read: 120 };
    if (count > max[action]) throw limit();
    tx.set(ref, { ...counters, [action]: count });
  });
}

function save(tx: Transaction, ref: DocumentReference, book: Snapshot) {
  if (Buffer.byteLength(JSON.stringify(book)) > 800_000) throw new DiaryError(413, "too-large");
  book.revision++;
  tx.set(ref, book);
  return book;
}

async function useInvite(uid: string, request: Extract<Command, { action: "join" | "preview" }>) {
  const invitation = invites().doc(hash(request.token));
  return getFirestore().runTransaction(async tx => {
    const data = (await tx.get(invitation)).data();
    if (!data || data.expiresAt.toMillis() <= Date.now()) throw invalidInvite();
    if (data.acceptedBy && data.acceptedBy !== uid &&
        !(request.action === "preview" && uid === data.issuer)) throw invalidInvite();
    const ref = books().doc(data.id);
    const book = (await tx.get(ref)).data() as Snapshot | undefined;
    if (!book || book.owner !== data.issuer) throw invalidInvite();
    const joined = book.members.some(member => member.uid === uid);
    if (request.action === "preview") {
      // A link can be opened before consent. Never return member identities or diary contents here.
      return {
        id: book.id, title: book.title, memberCount: book.members.length, joined,
        redeemed: Boolean(data.acceptedBy), expiresAt: data.expiresAt.seconds,
      };
    }
    // A successful redemption by an existing member must not leave a reusable link.
    if (!data.acceptedBy) tx.update(invitation, { acceptedBy: uid });
    if (joined) return book;
    if (book.members.length >= 8) throw limit();
    book.members.push({ uid, name: request.name });
    return save(tx, ref, book);
  });
}

// The SDK retries the transaction on contention. Never update a photo document separately
// from its manifest entry, or consume a one-use invitation separately from membership.
async function change(uid: string, request: Exclude<Command, { action: "preview" | "join" | "read" }>) {
  const ref = books().doc(request.id);
  return getFirestore().runTransaction(async tx => {
    const book = (await tx.get(ref)).data() as Snapshot | undefined;
    if (request.action === "create") {
      if (book) {
        if (book.owner !== uid) throw forbidden();
        return book;
      }
      return save(tx, ref, {
        id: request.id, title: request.title, date: request.date, dayZone: request.dayZone,
        owner: uid, revision: 0, members: [{ uid, name: request.name }], photos: [], scenes: [],
      });
    }
    requireMember(book, uid);
    if (request.action === "invite") {
      if (book.owner !== uid) throw forbidden();
      if (book.members.length >= 8) throw limit();
      const token = randomBytes(32).toString("base64url");
      const expiresAt = now() + 86400;
      tx.create(invites().doc(hash(token)), {
        id: book.id, issuer: uid, expiresAt: Timestamp.fromMillis(expiresAt * 1000),
      });
      return { token, expiresAt };
    }
    if (request.action === "edit") {
      editScene(book, uid, request);
      return save(tx, ref, book);
    }
    const photo = book.photos.find(item => item.id === request.photoID);
    const image = ref.collection("images").doc(request.photoID);
    if (request.action === "image") {
      if (!photo) throw missing();
      const bytes = (await tx.get(image)).get("jpeg") as Buffer | undefined;
      if (!bytes) throw missing();
      return { jpeg: bytes.toString("base64") };
    }
    if (photo && photo.uid !== uid) throw forbidden();
    // An offline remove can arrive before the corresponding upload. Retain just an
    // ownership tombstone so that a late retry cannot bring the JPEG back.
    if (!photo && (request.action === "add" || request.action === "remove")) {
      const prior = await tx.get(image);
      if (prior.exists) {
        if (prior.get("deletedBy") !== uid) throw forbidden();
        return book;
      }
    }
    switch (request.action) {
      case "add":
        if (photo) return book;
        if (book.photos.length >= 200) throw limit();
        tx.create(image, { jpeg: request.jpeg });
        book.photos.push({ id: request.photoID, minute: request.minute, uid });
        break;
      case "retime":
        if (!photo) throw missing();
        if (photo.minute === request.minute) return book;
        photo.minute = request.minute;
        break;
      case "remove":
        tx.set(image, { deletedBy: uid });
        if (!photo) return book;
        book.photos = book.photos.filter(item => item.id !== request.photoID);
        break;
    }
    book.photos.sort((a, b) => a.minute - b.minute);
    return save(tx, ref, book);
  });
}

// A Firestore listener avoids a read on every camera frame or timer tick. The initial
// snapshot also closes the race between sending a revision number and attaching.
async function read(uid: string, request: Extract<Command, { action: "read" }>, signal: AbortSignal) {
  const ref = books().doc(request.id);
  if (request.revision === undefined) {
    const book = (await ref.get()).data() as Snapshot | undefined;
    requireMember(book, uid);
    return book;
  }
  return new Promise<Snapshot>((resolve, reject) => {
    let latest: Snapshot | undefined;
    const cancel = () => finish(new DiaryError(408, "timeout"));
    const timer = setTimeout(() => finish(), 15_000);
    const unsubscribe = ref.onSnapshot(snapshot => {
      const book = snapshot.data() as Snapshot | undefined;
      try { requireMember(book, uid); }
      catch (err) { finish(err); return; }
      latest = book;
      if (book.revision !== request.revision) finish();
    }, finish);
    function finish(error?: unknown) {
      clearTimeout(timer);
      signal.removeEventListener("abort", cancel);
      unsubscribe();
      if (error || !latest) reject(error ?? new DiaryError(503, "unavailable"));
      else resolve(latest);
    }
    if (signal.aborted) cancel();
    else signal.addEventListener("abort", cancel, { once: true });
  });
}

export const sharedDiary = onRequest(
  { region: "asia-northeast1", maxInstances: 10, concurrency: 40, timeoutSeconds: 45, cors: false },
  async (request, response) => {
    response.set("Cache-Control", "private, no-store");
    const abort = new AbortController();
    response.once("close", () => abort.abort());
    try {
      if (request.method !== "POST") throw new DiaryError(405, "method");
      if (!request.is("application/json")) throw new DiaryError(415, "content-type");
      if (request.rawBody.length > 2_000_000) throw new DiaryError(413, "too-large");
      const uid = await authenticate(request.get("authorization"));
      const input = command(request.body);
      await checkQuota(uid, input.action);
      const result = input.action === "read" ? await read(uid, input, abort.signal)
        : input.action === "join" || input.action === "preview" ? await useInvite(uid, input)
        : await change(uid, input);
      if (!abort.signal.aborted) response.json(result);
    } catch (err) {
      if (abort.signal.aborted) return;
      if (err instanceof DiaryError) response.status(err.status).json({ error: err.message });
      else response.status(500).json({ error: "internal" });
    }
  },
);
