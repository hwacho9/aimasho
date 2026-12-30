import { randomUUID } from "node:crypto";
import { getFirestore, Timestamp, type DocumentReference, type Transaction } from "firebase-admin/firestore";
import type { EditActivity } from "./activity.js";
import { dayField, hash, type Snapshot } from "./domain.js";
import { activeInvitations, type InvitationRecord } from "./invitations.js";
import { assertActive } from "./accountGuard.js";
import { blockSets, hidden, visibleRecipients } from "./moderation.js";

// Separate from the short-lived APNs queue. Store only references. Resolve the
// title, name and permission to see them from the live books on every request.
const history = () => getFirestore().collection("sharedDiaryHistory");
const limit = 50;
const lifetime = 30 * 86400;
const photoWindow = 90;
const seconds = () => Math.floor(Date.now() / 1000);
type Kind = "inviteReceived" | "inviteSent" | "accepted" | "declined" | "joined" | "photo" | EditActivity["kind"];
type Change = {
  kind: Kind | "clearIncoming"; personHash: string; diaryID: string;
  sourceID?: string; expiresAt?: number; dayOffset?: number; hour?: number; page?: number;
  photoIDs?: string[];
};
type Entry = Change & { kind: Kind; id: string; createdAt: number; startedAt?: number };
type Summary = Pick<Snapshot, "title" | "owner" | "members"> & Partial<Pick<Snapshot, "photos">>;
type Pending = Map<string, Timestamp>;

function expiry(item: Entry) {
  return Math.min(item.expiresAt ?? Infinity, item.createdAt + lifetime);
}

export function nextHistory(items: Entry[], changes: Change[], now: number): Entry[] {
  let result = items.filter(item => expiry(item) > now);
  for (const change of changes) {
    const { kind, diaryID, personHash } = change;
    let sourceID = change.sourceID;
    if (kind === "inviteSent" || kind === "inviteReceived" || kind === "clearIncoming" ||
        kind === "accepted" || kind === "declined" || kind === "joined") {
      const replace = kind === "inviteReceived" || kind === "clearIncoming" ? "inviteReceived" : "inviteSent";
      const matches = (item: Entry) => item.kind === replace && item.diaryID === diaryID && item.personHash === personHash;
      if (kind === "declined") sourceID = result.find(matches)?.sourceID;
      result = result.filter(item => !matches(item));
      // Pre-history invitations have no source from which to resolve a declined friend's name.
      if (kind === "clearIncoming" || (kind === "declined" && !sourceID)) continue;
    }
    const entry: Entry = { ...change, kind, ...(sourceID ? { sourceID } : {}), id: randomUUID(), createdAt: now };
    // Merge only consecutive uploads already delivered to this recipient. A
    // new member must never inherit a previous member's batch of photos.
    const previous = result[0];
    if (kind === "photo" && previous?.kind === "photo" && previous.diaryID === diaryID &&
        (previous.dayOffset ?? 0) === (change.dayOffset ?? 0) &&
        previous.personHash === personHash && previous.photoIDs && change.photoIDs) {
      const startedAt = previous.startedAt ?? previous.createdAt;
      if (now >= previous.createdAt && now - startedAt <= photoWindow) {
        result.shift();
        entry.startedAt = startedAt;
        entry.photoIDs = [...change.photoIDs, ...previous.photoIDs].slice(0, 200);
      }
    }
    result.unshift(entry);
  }
  return result.slice(0, limit);
}

export function saveHistory(tx: Transaction, ref: DocumentReference, items: Entry[]) {
  // Reads and writes prune the history even when Firestore TTL isn't configured.
  if (!items.length) tx.delete(ref);
  else tx.set(ref, { items, personHashes: [...new Set(items.map(item => item.personHash))],
    expiresAt: Timestamp.fromMillis(Math.max(...items.map(expiry)) * 1000) });
}

// Always called after validation and before the first transaction write. One
// read and write per recipient, including when the owner invites several friends.
async function record(tx: Transaction, updates: Map<string, Change[]>) {
  const latest = new Map<string, Entry>();
  if (!updates.size) return latest;
  const refs = [...updates.keys()].sort().map(key => history().doc(key));
  const docs = await tx.getAll(...refs);
  const now = seconds();
  for (const doc of docs) {
    const items = (doc.get("items") ?? []) as Entry[];
    const next = nextHistory(items, updates.get(doc.id)!, now);
    if (next.length || items.length) saveHistory(tx, doc.ref, next);
    if (next.length) latest.set(doc.id, next[0]);
  }
  return latest;
}

export async function recordInvitations(tx: Transaction, diaryID: string, owner: string,
  friends: { uid: string; sourceID: string }[], expiresAt: number) {
  const sender = hash(owner);
  const outgoing: Change[] = [];
  const updates = new Map<string, Change[]>([[sender, outgoing]]);
  for (const { uid, sourceID } of friends) {
    const recipient = hash(uid);
    outgoing.push({ kind: "inviteSent", diaryID, personHash: recipient, sourceID, expiresAt });
    updates.set(recipient, [{ kind: "inviteReceived", diaryID, personHash: sender, expiresAt }]);
  }
  await record(tx, updates);
}

export async function recordResponse(tx: Transaction, book: Snapshot, uid: string, kind: "accepted" | "declined" | "joined") {
  const owner = hash(book.owner), guest = hash(uid);
  const updates = new Map<string, Change[]>([[owner, [{ kind, diaryID: book.id, personHash: guest }]]]);
  if (kind !== "joined") {
    updates.set(guest, [{ kind: "clearIncoming", diaryID: book.id, personHash: owner }]);
  }
  await record(tx, updates);
}

export async function recordEdit(tx: Transaction, activity: EditActivity, uid: string) {
  const { kind, diaryID, hour, page, recipients } = activity;
  const change = { kind, diaryID, ...dayField(activity.dayOffset), hour, page, personHash: hash(uid) };
  await record(tx, new Map(recipients.map(recipient => [recipient, [change]])));
}

export async function recordPhoto(tx: Transaction, book: Snapshot, uid: string, photoID: string, dayOffset?: number) {
  const change: Change = { kind: "photo", diaryID: book.id, ...dayField(dayOffset), personHash: hash(uid), photoIDs: [photoID] };
  const peers = await visibleRecipients(tx, book, book.members.filter(member => member.uid !== uid).map(member => hash(member.uid)));
  const latest = await record(tx, new Map(peers.map(id => [id, [change]])));
  // Only the first upload in each recipient's batch starts a push. Someone
  // joining mid-batch can still get their own first alert.
  return [...latest].filter(([, entry]) => entry.photoIDs?.length === 1).map(([owner]) => owner);
}

export function visibleActivity(item: Entry, uid: string, books: Map<string, Summary>, waiting: Map<string, Pending>,
  multiDay = true) {
  const { id, diaryID, kind, createdAt, personHash } = item;
  const book = books.get(diaryID);
  if (!book || hash(uid) === personHash) return;
  const member = book.members.some(m => m.uid === uid);
  const actor = book.members.find(m => hash(m.uid) === personHash);
  const common = { id, diaryID, kind, createdAt, title: book.title };
  // A pending recipient may see exactly the same preview as the invitation inbox.
  if (kind === "inviteReceived") {
    const deadline = waiting.get(diaryID)?.get(uid);
    if (!member && deadline && actor?.uid === book.owner) {
      return { ...common, person: actor.name, expiresAt: deadline.seconds };
    }
    return;
  }
  if (!member) return;
  if (kind === "inviteSent" || kind === "declined") {
    const source = item.sourceID ? books.get(item.sourceID) : undefined;
    if (uid !== book.owner || !source?.members.some(m => m.uid === uid)) return;
    const friend = source.members.find(m => hash(m.uid) === personHash);
    if (!friend) return;
    if (kind === "declined") return { ...common, person: friend.name };
    const deadline = waiting.get(diaryID)?.get(friend.uid);
    if (!actor && deadline) return { ...common, person: friend.name, expiresAt: deadline.seconds };
    return;
  }
  if (!actor || ((kind === "joined" || kind === "accepted") && uid !== book.owner)) return;
  if (kind === "photo") {
    // Resolve against the current manifest, not the hour or page at upload.
    const photos = new Map(book.photos?.filter(p => p.uid === actor.uid && (multiDay || !p.dayOffset)).map(p => [p.id, p]));
    const ids = item.photoIDs?.filter(id => photos.has(id));
    if (!ids?.length) return;
    const photo = photos.get(ids[0])!;
    return { ...common, person: actor.name, personUID: actor.uid, photoID: photo.id, ...dayField(photo.dayOffset),
      hour: Math.floor(photo.minute / 60), ...(ids.length > 1 ? { photoCount: ids.length } : {}) };
  }
  if (!multiDay && item.dayOffset) return;
  return { ...common, person: actor.name, personUID: actor.uid,
    ...(item.hour === undefined ? {} : { ...dayField(item.dayOffset), hour: item.hour, page: item.page }) };
}

export async function activityHistory(uid: string, multiDay: boolean) {
  const db = getFirestore();
  return db.runTransaction(async tx => {
    await assertActive(tx, uid);
    const ref = history().doc(hash(uid));
    const stored = ((await tx.get(ref)).get("items") ?? []) as Entry[];
    const recent = nextHistory(stored, [], seconds());
    const { outgoing, either } = await blockSets(tx, uid);
    const ids = new Set(recent.map(item => item.diaryID));
    const pendingIDs = new Set<string>();
    const photoBooks = new Set<string>();
    for (const item of recent) {
      if (item.sourceID) ids.add(item.sourceID);
      if (item.kind === "inviteSent" || item.kind === "inviteReceived") pendingIDs.add(item.diaryID);
      if (item.kind === "photo") photoBooks.add(item.diaryID);
    }
    const books = new Map<string, Summary>();
    for (const withPhotos of [false, true]) {
      const refs = [...ids].filter(id => photoBooks.has(id) === withPhotos).map(id => db.collection("sharedDiaries").doc(id));
      if (!refs.length) continue;
      const fieldMask = ["title", "owner", "members"];
      if (withPhotos) fieldMask.push("photos");
      const docs = await tx.getAll(...refs, { fieldMask });
      for (const doc of docs) {
        const book = doc.data() as Summary | undefined;
        // Deleted diary markers have no members.
        if (book?.members && !hidden(book, outgoing)) books.set(doc.id, book);
      }
    }
    const waiting = new Map<string, Pending>();
    if (pendingIDs.size) {
      const docs = await tx.getAll(...Array.from(pendingIDs, id => db.collection("sharedDiaryRequests").doc(id)));
      for (const doc of docs) waiting.set(doc.id, activeInvitations(doc.data() as InvitationRecord | undefined));
    }
    const keep: Entry[] = [];
    const items = recent.flatMap(item => {
      if (either.has(item.personHash)) return [];
      const book = books.get(item.diaryID);
      if (book && item.kind === "inviteReceived" && hidden(book, either)) return [];
      const visible = visibleActivity(item, uid, books, waiting);
      if (!visible) return [];
      // Always prune against the full manifest. A legacy reader cannot erase
      // another day's events or photos that have since moved to a different day.
      keep.push(item);
      const projected = multiDay ? visible : visibleActivity(item, uid, books, waiting, false);
      return projected ? [projected] : [];
    });
    if (keep.length !== stored.length) saveHistory(tx, ref, keep);
    return { items };
  });
}
