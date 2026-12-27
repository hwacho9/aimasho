import { Timestamp } from "firebase-admin/firestore";

// Keep the existing array-contains index and the latest expiry for cleanup.
// One batch (including legacy documents) needs only recipients and expiresAt.
export type InvitationRecord = {
  recipients: string[];
  expiresAt: Timestamp;
  earlierExpirations?: { uid: string; expiresAt: Timestamp }[];
};

export function activeInvitations(record: InvitationRecord | undefined, at = Date.now()) {
  const waiting = new Map<string, Timestamp>();
  if (!record || record.expiresAt.toMillis() <= at) return waiting;
  for (const uid of record.recipients) {
    const expiry = record.earlierExpirations?.find(item => item.uid === uid)?.expiresAt ?? record.expiresAt;
    if (expiry.toMillis() > at) waiting.set(uid, expiry);
  }
  return waiting;
}

export function invitationRecord(waiting: Map<string, Timestamp>): InvitationRecord {
  const expiresAt = Timestamp.fromMillis(Math.max(...Array.from(waiting.values(), value => value.toMillis())));
  const earlierExpirations = Array.from(waiting, ([uid, expiresAt]) => ({ uid, expiresAt }))
    .filter(item => item.expiresAt.toMillis() < expiresAt.toMillis());
  return { recipients: [...waiting.keys()], expiresAt, ...(earlierExpirations.length ? { earlierExpirations } : {}) };
}
