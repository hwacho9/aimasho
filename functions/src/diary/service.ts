import { randomBytes } from "node:crypto";
import { activityForEdit, activityForPhoto, deviceCommand, queueDiaryActivity, registerDevice } from "./activity.js";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, getFirestore, Timestamp, type DocumentReference, type Query, type Transaction } from "firebase-admin/firestore";
import { onRequest } from "firebase-functions/v2/https";
import { activeInvitations, invitationRecord, type InvitationRecord } from "./invitations.js";
import { activityHistory, recordEdit, recordInvitations, recordPhoto, recordResponse } from "./history.js";
import {
  albumDeletion, chronologicalPhotos, command, dayField, DiaryError, editScene, hash, legacySnapshot,
  prunePhotoOrder, requireMember, retimePhoto, updateAlbum,
  type Command, type Snapshot, type StoredAlbum,
} from "./domain.js";

// These private top-level collections have no matching client Firestore rules.
// A book stores its entire revisioned manifest, never the JPEG bytes or invitation secret.
const books = () => getFirestore().collection("sharedDiaries");
const invites = () => getFirestore().collection("sharedDiaryInvites");
const requests = () => getFirestore().collection("sharedDiaryRequests");
const avatarRef = (uid: string) => getFirestore().collection("sharedDiaryAvatars").doc(hash(uid));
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
async function checkQuota(uid: string, action: Command["action"] | "notifications") {
  const ref = getFirestore().collection("sharedDiaryQuotas").doc(hash(uid));
  await getFirestore().runTransaction(async tx => {
    const minute = Math.floor(now() / 60);
    const data = (await tx.get(ref)).data();
    const counters = data?.minute === minute ? data : { minute };
    const count = (counters[action] ?? 0) + 1;
    const max = { notifications: 30, invite: 20, create: 12, preview: 60, join: 30, add: 60, image: 240, remove: 240,
      inbox: 30, activity: 30, pending: 60, inviteFriends: 20, accept: 30, decline: 30,
      edit: 120, retime: 120, read: 120, avatar: 60, setAvatar: 20, avatars: 120, updateAlbum: 30, deleteAlbum: 12 };
    if (count > max[action]) throw limit();
    tx.set(ref, { ...counters, [action]: count });
  });
}

type AvatarCommand = Extract<Command, { action: "avatar" | "setAvatar" | "avatars" }>;

// Icons are account-wide. Never take a UID from the request or put icons in an invitation or a book.
async function profileIcons(uid: string, request: AvatarCommand) {
  if (request.action === "avatars") {
    return getFirestore().runTransaction(async tx => {
      const book = (await tx.get(books().doc(request.id))).data() as StoredAlbum | undefined;
      requireMember(book, uid);
      const refs = book.members.map(member => avatarRef(member.uid));
      const docs = await tx.getAll(...refs);
      const icons = new Map(docs.map(doc => [doc.id, doc.get("avatar")]));
      return { avatars: book.members.map((member, i) => ({ uid: member.uid, avatar: icons.get(refs[i].id) ?? null })) };
    }, { readOnly: true });
  }
  const ref = avatarRef(uid);
  if (request.action === "avatar") return { avatar: (await ref.get()).get("avatar") ?? null };
  const { avatar } = request;
  if (avatar === null) await ref.delete();
  else await ref.set({ avatar });
  return { avatar };
}

function save(tx: Transaction, ref: DocumentReference, book: Snapshot) {
  if (Buffer.byteLength(JSON.stringify(book)) > 800_000) throw new DiaryError(413, "too-large");
  book.revision++;
  tx.set(ref, book);
  return book;
}

// Only people who already shared a diary may send a direct invitation. A local
// tag or a guessed UID is insufficient. Never put pending friends on a manifest.
async function inviteFriends(tx: Transaction, uid: string, id: string,
  friends: Extract<Command, { action: "inviteFriends" }>["friends"], book?: Snapshot) {
  if (book && book.owner !== uid || friends.some(friend => friend.uid === uid)) throw forbidden();
  const waiting = book ? await pending(tx, id) : new Map<string, Timestamp>();
  const members = new Set(book ? book.members.map(member => member.uid) : [uid]);
  const fresh = friends.filter(friend => !members.has(friend.uid) && !waiting.has(friend.uid));
  // A retry after a lost response must not send a second request or renew a seat.
  if (!fresh.length) return { recipients: [...waiting.keys()] };
  if (members.size + waiting.size + fresh.length > 8) throw limit();
  const ids = new Set(fresh.map(friend => friend.sourceID));
  const sources = await tx.getAll(...Array.from(ids, id => books().doc(id)), { fieldMask: ["members"] });
  const expiry = Timestamp.fromMillis((now() + 86400) * 1000);
  for (const friend of fresh) {
    const source = sources.find(doc => doc.id === friend.sourceID)?.get("members") as Snapshot["members"] | undefined;
    if (!source?.some(member => member.uid === uid) || !source.some(member => member.uid === friend.uid)) throw forbidden();
    waiting.set(friend.uid, expiry);
  }
  const record = invitationRecord(waiting);
  await recordInvitations(tx, id, uid, fresh, expiry.seconds);
  if (book) tx.set(requests().doc(id), record);
  else tx.create(requests().doc(id), record);
  return { recipients: record.recipients };
}

async function inbox(uid: string) {
  return getFirestore().runTransaction(async tx => {
    const results = await tx.get(requests().where("recipients", "array-contains", uid).limit(30));
    const matches = results.docs.map(doc => ({ doc, waiting: activeInvitations(doc.data() as InvitationRecord) }));
    const current = matches.filter(({ waiting }) => waiting.has(uid));
    const albums = current.length ? await tx.getAll(...current.map(({ doc }) => books().doc(doc.id)),
      { fieldMask: ["title", "owner", "members"] }) : [];
    for (const { doc, waiting } of matches) {
      if (!waiting.size) tx.delete(doc.ref);
      else if (waiting.size < doc.get("recipients").length) tx.set(doc.ref, invitationRecord(waiting));
    }
    return { invitations: current.flatMap(({ doc, waiting }) => {
      const album = albums.find(album => album.id === doc.id)?.data() as Snapshot | undefined;
      const sender = album?.members?.find(member => member.uid === album.owner);
      const expiry = waiting.get(uid);
      if (!sender || !album || !expiry) return [];
      return [{ id: doc.id, title: album.title, sender: sender.name, expiresAt: expiry.seconds }];
    }) };
  });
}

async function pending(tx: Transaction, id: string) {
  const doc = await tx.get(requests().doc(id));
  return activeInvitations(doc.data() as InvitationRecord | undefined);
}

// Accepting a direct invitation and joining by link use the same capacity
// check. A forwarded link cannot take a seat reserved for an invited friend.
async function joinBook(tx: Transaction, uid: string, book: Snapshot, request: Extract<Command,
  { action: "accept" | "decline" | "join" }>) {
  if (book.members.some(member => member.uid === uid)) {
    if (request.action === "decline") throw invalidInvite();
    return book;
  }
  const waiting = await pending(tx, book.id);
  const direct = waiting.delete(uid);
  if (!direct && request.action !== "join") throw invalidInvite();
  if (request.action !== "decline" && book.members.length + waiting.size >= 8) throw limit();
  await recordResponse(tx, book, uid, request.action === "decline" ? "declined" : direct ? "accepted" : "joined");
  if (direct) {
    const ref = requests().doc(book.id);
    if (!waiting.size) tx.delete(ref);
    else tx.set(ref, invitationRecord(waiting));
  }
  if (request.action === "decline") return { declined: true, id: book.id };
  book.members.push({ uid, name: request.name });
  return save(tx, books().doc(book.id), book);
}

async function useInvite(uid: string, request: Extract<Command, { action: "join" | "preview" }>) {
  const invitation = invites().doc(hash(request.token));
  return getFirestore().runTransaction(async tx => {
    const data = (await tx.get(invitation)).data();
    if (!data || data.expiresAt.toMillis() <= Date.now()) throw invalidInvite();
    if (data.acceptedBy && data.acceptedBy !== uid &&
        !(request.action === "preview" && uid === data.issuer)) throw invalidInvite();
    const ref = books().doc(data.id);
    const book = (await tx.get(ref)).data() as StoredAlbum | undefined;
    if (!book || "deleted" in book || book.owner !== data.issuer) throw invalidInvite();
    const joined = book.members.some(member => member.uid === uid);
    if (request.action === "preview") {
      // A link can be opened before consent. Never return member identities or diary contents here.
      return {
        id: book.id, title: book.title, memberCount: book.members.length, joined,
        redeemed: Boolean(data.acceptedBy), expiresAt: data.expiresAt.seconds,
      };
    }
    const result = await joinBook(tx, uid, book, request);
    // Builds that promised a single recipient keep their original contract.
    if (data.reusable !== true && !data.acceptedBy) tx.update(invitation, { acceptedBy: uid });
    return result;
  });
}

// Only fetch references. Ten 700 KB JPEG deletions fit in one Firestore commit.
async function purge(query: Query, batchSize: number) {
  const page = query.select().limit(batchSize);
  while (true) {
    const docs = await page.get();
    if (docs.empty) return;
    const batch = getFirestore().batch();
    for (const doc of docs.docs) batch.delete(doc.ref);
    await batch.commit();
    if (docs.size < batchSize) return;
  }
}

function hasOtherDays(book: Snapshot) {
  return book.photos.some(photo => photo.dayOffset) || book.scenes.some(scene => scene.dayOffset);
}

// Older versions delete the local original when their own upload disappears
// from a snapshot. Keep that cache intact until the device can see every day.
function requireSafeLegacyView(book: Snapshot, uid: string) {
  if (book.photos.some(photo => photo.uid === uid && photo.dayOffset)) {
    throw new DiaryError(409, "update-required");
  }
}

async function deleteAlbum(uid: string, request: Extract<Command, { action: "deleteAlbum" }>, multiDay: boolean) {
  const db = getFirestore();
  const ref = books().doc(request.id);
  await db.runTransaction(async tx => {
    const book = (await tx.get(ref)).data() as StoredAlbum | undefined;
    const deletion = albumDeletion(book, uid, request.revision);
    if (!deletion) return;
    if (!multiDay && book && !("deleted" in book) && hasOtherDays(book)) throw new DiaryError(409, "conflict");
    const profiles = deletion.members.filter(id => /^[A-Za-z0-9_-]{1,128}$/.test(id))
      .map(id => db.collection("users").doc(id));
    if (profiles.length) {
      const docs = await tx.getAll(...profiles, { fieldMask: ["diaryBookIDs"] });
      for (const doc of docs) {
        const ids = doc.get("diaryBookIDs");
        if (Array.isArray(ids) && ids.includes(request.id)) {
          tx.update(doc.ref, { diaryBookIDs: FieldValue.arrayRemove(request.id) });
        }
      }
    }
    tx.delete(requests().doc(request.id));
    tx.set(ref, deletion.marker);
  });
  // The marker blocks all further reads, uploads, invites and joins. Repeating
  // this after a partial failure cannot affect any live album.
  await Promise.all([purge(ref.collection("images"), 10), purge(invites().where("id", "==", request.id), 100)]);
  return { deleted: true, id: request.id };
}

// The SDK retries the transaction on contention. Never update a photo document separately
// from its manifest entry, or modify invitations separately from membership.
async function change(uid: string, request: Exclude<Command, AvatarCommand | { action: "preview" | "join" | "read" | "deleteAlbum" | "inbox" | "activity" }>,
  multiDay: boolean) {
  if (!multiDay && ((request.action === "edit" && request.scene.dayOffset) ||
      (("dayOffset" in request) && request.dayOffset))) throw new DiaryError(400, "invalid");
  const ref = books().doc(request.id);
  return getFirestore().runTransaction(async tx => {
    const book = (await tx.get(ref)).data() as StoredAlbum | undefined;
    if (request.action === "create" && !book) {
      if (request.friends) await inviteFriends(tx, uid, request.id, request.friends);
      return save(tx, ref, {
        id: request.id, title: request.title, date: request.date, dayZone: request.dayZone,
        ...(request.place ? { place: request.place } : {}),
        owner: uid, revision: 0, members: [{ uid, name: request.name }], photos: [], scenes: [],
      });
    }
    if (request.action === "accept" || request.action === "decline") {
      if (!book || "deleted" in book) throw invalidInvite();
      return joinBook(tx, uid, book, request);
    }
    requireMember(book, uid);
    if (!multiDay) {
      if ("photoID" in request && book.photos.some(photo => photo.id === request.photoID && photo.dayOffset)) {
        throw missing();
      }
      if ((request.action === "invite" || request.action === "inviteFriends") && hasOtherDays(book)) {
        throw new DiaryError(409, "update-required");
      }
      if (request.action !== "pending" && request.action !== "image") requireSafeLegacyView(book, uid);
    }
    if (request.action === "create") {
      if (book.owner !== uid) throw forbidden();
      return book;
    }
    if (request.action === "updateAlbum") {
      if (!multiDay && hasOtherDays(book) && (book.date !== request.date || book.dayZone !== request.dayZone)) {
        throw new DiaryError(409, "conflict");
      }
      return updateAlbum(book, uid, request) ? save(tx, ref, book) : book;
    }
    if (request.action === "inviteFriends") {
      return inviteFriends(tx, uid, book.id, request.friends, book);
    }
    if (request.action === "pending") {
      if (book.owner !== uid) throw forbidden();
      return { recipients: [...(await pending(tx, book.id)).keys()] };
    }
    if (request.action === "invite") {
      if (book.owner !== uid) throw forbidden();
      if (book.members.length + (await pending(tx, book.id)).size >= 8) throw limit();
      const token = randomBytes(32).toString("base64url");
      const expiresAt = now() + 86400;
      tx.create(invites().doc(hash(token)), {
        id: book.id, issuer: uid, expiresAt: Timestamp.fromMillis(expiresAt * 1000),
        reusable: request.reusable === true,
      });
      return { token, expiresAt };
    }
    if (request.action === "edit") {
      const event = activityForEdit(book, uid, request.scene);
      editScene(book, uid, request);
      if (event) {
        await recordEdit(tx, event, uid);
        queueDiaryActivity(tx, event, book.revision + 1);
      }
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
      case "add": {
        if (photo) return book;
        if (book.photos.length >= 200) throw limit();
        const recipients = await recordPhoto(tx, book, uid, request.photoID, request.dayOffset);
        tx.create(image, { jpeg: request.jpeg });
        book.photos.push({ id: request.photoID, ...dayField(request.dayOffset), minute: request.minute, uid,
          ...(request.place ? { place: request.place } : {}) });
        book.photos.sort(chronologicalPhotos);
        const event = activityForPhoto(book, request.photoID, recipients);
        if (event) queueDiaryActivity(tx, event, book.revision + 1);
        return save(tx, ref, book);
      }
      case "retime":
        if (!photo) throw missing();
        if (!retimePhoto(book, photo, request)) return book;
        break;
      case "remove":
        tx.set(image, { deletedBy: uid });
        if (!photo) return book;
        prunePhotoOrder(book, photo);
        book.photos = book.photos.filter(item => item.id !== request.photoID);
        break;
    }
    book.photos.sort(chronologicalPhotos);
    return save(tx, ref, book);
  });
}

// A Firestore listener avoids a read on every camera frame or timer tick. The initial
// snapshot also closes the race between sending a revision number and attaching.
async function read(uid: string, request: Extract<Command, { action: "read" }>, signal: AbortSignal) {
  const ref = books().doc(request.id);
  if (request.revision === undefined) {
    const book = (await ref.get()).data() as StoredAlbum | undefined;
    requireMember(book, uid);
    return book;
  }
  return new Promise<Snapshot>((resolve, reject) => {
    let latest: Snapshot | undefined;
    const cancel = () => finish(new DiaryError(408, "timeout"));
    const timer = setTimeout(() => finish(), 15_000);
    const unsubscribe = ref.onSnapshot(snapshot => {
      const book = snapshot.data() as StoredAlbum | undefined;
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
      const multiDay = request.get("X-Diary-Multi-Day") === "1";
      const input = request.body?.action === "notifications" ? deviceCommand(request.body) : command(request.body);
      await checkQuota(uid, input.action);
      const result = input.action === "notifications" ? await registerDevice(uid, input, multiDay)
        : input.action === "read" ? await read(uid, input, abort.signal)
        : input.action === "inbox" ? await inbox(uid)
        : input.action === "activity" ? await activityHistory(uid, multiDay)
        : input.action === "deleteAlbum" ? await deleteAlbum(uid, input, multiDay)
        : input.action === "join" || input.action === "preview" ? await useInvite(uid, input)
        : input.action === "avatar" || input.action === "setAvatar" || input.action === "avatars" ? await profileIcons(uid, input)
        : await change(uid, input, multiDay);
      if (abort.signal.aborted) return;
      if (!multiDay && "scenes" in result) {
        requireSafeLegacyView(result, uid);
        response.json(legacySnapshot(result));
      } else response.json(result);
    } catch (err) {
      if (abort.signal.aborted) return;
      if (err instanceof DiaryError) response.status(err.status).json({ error: err.message });
      else response.status(500).json({ error: "internal" });
    }
  },
);
