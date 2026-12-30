import { getFirestore, Timestamp, type DocumentReference, type Transaction } from "firebase-admin/firestore";
import { assertActive } from "./accountGuard.js";
import { DiaryError, hash, requireMember, type Snapshot, type StoredAlbum } from "./domain.js";

// Neither collection has a direct client rule. The actor always comes from Firebase Auth.
const blocks = () => getFirestore().collection("sharedDiaryBlocks");
const reports = () => getFirestore().collection("sharedDiaryReports");
const reasons = new Set(["harassment", "inappropriate", "privacy", "spam", "other"]);
const graphemes = new Intl.Segmenter(undefined, { granularity: "grapheme" });
const invalid = () => new DiaryError(400, "invalid");
type Member = Snapshot["members"][number];
type Members = Pick<Snapshot, "members">;
type Command =
  | { action: "blockedUsers" }
  | { action: "unblockUser"; targetUID: string }
  | { action: "blockUser"; id: string; targetUID: string }
  | { action: "reportUser"; id: string; targetUID: string; reason: string; details?: string };

export function moderationCommand(input: unknown): Command | undefined {
  if (!input || typeof input !== "object" || Array.isArray(input)) return;
  const { action, id, targetUID, reason, details } = input as Record<string, unknown>;
  if (action !== "reportUser" && action !== "blockUser" && action !== "unblockUser" && action !== "blockedUsers") return;
  const keys = Object.keys(input);
  if (action === "blockedUsers") {
    if (keys.length !== 1) throw invalid();
    return { action };
  }
  if (typeof targetUID !== "string" || !targetUID.trim() || targetUID.length > 128) throw invalid();
  if (action === "unblockUser") {
    if (keys.length !== 2) throw invalid();
    return { action, targetUID };
  }
  if (typeof id !== "string" || !/^[0-9A-F]{8}-(?:[0-9A-F]{4}-){3}[0-9A-F]{12}$/.test(id)) throw invalid();
  if (action === "blockUser") {
    if (keys.length !== 3) throw invalid();
    return { action, id, targetUID };
  }
  if (typeof reason !== "string" || !reasons.has(reason) || keys.length !== (details === undefined ? 4 : 5)) throw invalid();
  if (details !== undefined && (typeof details !== "string" || Buffer.byteLength(details) > 8192 ||
      [...graphemes.segment(details)].length > 500)) throw invalid();
  return { action, id, targetUID, reason, ...(details?.trim() ? { details: details.trim() } : {}) };
}

function saveBlocks(tx: Transaction, ref: DocumentReference, blocked: Member[]) {
  if (blocked.length) tx.set(ref, { blocked, targets: blocked.map(member => hash(member.uid)) });
  else tx.delete(ref);
  return { blocked };
}

export async function moderate(uid: string, request: Command) {
  const db = getFirestore();
  const ref = blocks().doc(hash(uid));
  if (request.action === "blockedUsers") return { blocked: (await ref.get()).get("blocked") ?? [] };
  if (request.targetUID === uid) throw invalid();
  return db.runTransaction(async tx => {
    await assertActive(tx, uid);
    if (request.action === "unblockUser") {
      const list: Member[] = (await tx.get(ref)).get("blocked") ?? [];
      return saveBlocks(tx, ref, list.filter(member => member.uid !== request.targetUID));
    }
    const book = (await tx.get(db.collection("sharedDiaries").doc(request.id))).data() as StoredAlbum | undefined;
    requireMember(book, uid);
    const target = book.members.find(member => member.uid === request.targetUID);
    if (!target) throw new DiaryError(403, "forbidden");
    await assertActive(tx, request.targetUID);
    if (request.action === "reportUser") {
      // The review queue stores only the reference and the reporter's input. No
      // copy of another person's diary, images, profile, or invite credentials.
      const { targetUID, id, reason, details } = request;
      tx.create(reports().doc(), {
        diaryID: id, reporterUID: uid, targetUID, reason, ...(details ? { details } : {}),
        parties: [hash(uid), hash(targetUID)], status: "pending", createdAt: Timestamp.now(),
      });
      return { reported: true };
    }
    const list: Member[] = (await tx.get(ref)).get("blocked") ?? [];
    if (list.some(member => member.uid === target.uid)) return { blocked: list };
    if (list.length >= 1000) throw new DiaryError(429, "limit");
    return saveBlocks(tx, ref, [...list, { uid: target.uid, name: target.name }]);
  });
}

// Existing albums stay on the server. Only the person who chose to block
// loses access to shared albums, so a member cannot lock out the creator.
export function hidden(book: Members, targets: Set<string>) {
  return book.members.some(member => targets.has(hash(member.uid)));
}

export async function requireVisible(uid: string, book: Members, tx?: Transaction) {
  if (book.members.length < 2) return;
  const ref = blocks().doc(hash(uid));
  const own = tx ? await tx.get(ref) : await ref.get();
  if (hidden(book, new Set(own.get("targets")))) throw new DiaryError(410, "blocked");
}

// Resolve both directions once for an inbox or a feed, never expose the reverse list.
export async function blockSets(tx: Transaction, uid: string) {
  const me = hash(uid);
  const own = await tx.get(blocks().doc(me));
  const reverse = await tx.get(blocks().where("targets", "array-contains", me).select());
  const outgoing = new Set<string>(own.get("targets"));
  return { outgoing, either: new Set([...outgoing, ...reverse.docs.map(doc => doc.id)]) };
}

// Compare each candidate only to the supplied group. Include candidates in the
// group when issuing a batch, but not when checking existing reservations.
export async function incompatible(tx: Transaction, group: string[], candidates: string[]) {
  const denied = new Set<string>();
  if (!candidates.length) return denied;
  const existing = new Set(group.map(hash));
  const fresh = new Map(candidates.map(uid => [hash(uid), uid]));
  const ids = new Set([...existing, ...fresh.keys()]);
  const docs = await tx.getAll(...Array.from(ids, id => blocks().doc(id)), { fieldMask: ["targets"] });
  for (const doc of docs) {
    const targets: string[] = doc.get("targets") ?? [];
    for (const other of targets) {
      if (fresh.has(doc.id) && existing.has(other)) denied.add(fresh.get(doc.id)!);
      if (existing.has(doc.id) && fresh.has(other)) denied.add(fresh.get(other)!);
    }
  }
  return denied;
}

// Recheck eligibility in the delivery transaction too. A block may have been
// added while the notification was waiting for APNs or a retry.
export async function visibleRecipients(tx: Transaction, book: Members, recipients: string[]) {
  if (!recipients.length) return [];
  const docs = await tx.getAll(...recipients.map(id => blocks().doc(id)), { fieldMask: ["targets"] });
  return docs.filter(doc => !hidden(book, new Set(doc.get("targets")))).map(doc => doc.id);
}

export async function eraseModeration(uid: string) {
  const db = getFirestore();
  const me = hash(uid);
  await blocks().doc(me).delete();
  const reverse = blocks().where("targets", "array-contains", me).select().limit(50);
  while (true) {
    const page = await reverse.get();
    if (page.empty) break;
    for (const doc of page.docs) {
      await db.runTransaction(async tx => {
        const list: Member[] = (await tx.get(doc.ref)).get("blocked") ?? [];
        saveBlocks(tx, doc.ref, list.filter(member => member.uid !== uid));
      });
    }
  }
  const query = reports().where("parties", "array-contains", me).select().limit(200);
  while (true) {
    const page = await query.get();
    if (page.empty) break;
    const batch = db.batch();
    for (const doc of page.docs) batch.delete(doc.ref);
    await batch.commit();
  }
}
