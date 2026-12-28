// Local demo emulators only. Admin reads below assert physical cleanup, not
// merely the absence of a record from the next client response.
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { initializeApp } from "firebase-admin/app";
import { FieldValue, getFirestore } from "firebase-admin/firestore";
const project = "demo-aimasho-e2e";
process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9099";
const db = getFirestore(initializeApp({ projectId: project }));
const base = "http://127.0.0.1:5001/" + project + "/asia-northeast1/";
const auth = "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:";
const firestore = "http://127.0.0.1:8080/v1/projects/" + project + "/databases/(default)/documents/";
const key = uid => createHash("sha256").update(uid).digest("hex");
const uuid = () => randomUUID().toUpperCase();
const post = async (url, body, user, status = 200) => {
  const res = await fetch(url, { method: "POST", headers: {
    "Content-Type": "application/json", ...(user && { Authorization: "Bearer " + user.idToken }),
    "X-Diary-Multi-Day": "1",
  }, body: JSON.stringify(body), signal: AbortSignal.timeout(45000) });
  const result = await res.json();
  assert.equal(res.status, status, JSON.stringify({ action: body.action, status: res.status, error: result.error }));
  return result;
};
const user = () => post(auth + "signUp?key=demo-test-key", { returnSecureToken: true });
const shared = (who, body, status) => post(base + "sharedDiary", body, who, status);
const deletion = (who, status = 200, body = { action: "deleteAccount" }) =>
  post(base + "deleteDiaryAccount", body, who, status);
const preflight = (who, status = 200) => deletion(who, status, { action: "checkDeletion" });
const missing = async path => assert.equal((await db.doc(path).get()).exists, false, path);
const [owner, guest, peer] = await Promise.all([user(), user(), user()]);
const uid = guest.localId, hash = key(uid);
const create = { action: "create", title: "Tokyo", date: 1719123123, dayZone: "Asia/Tokyo", name: "Author" };
const id = uuid(), owned = uuid(), pending = uuid();
const jpeg = readFileSync(new URL("../../Aimasho/Resources/beach.jpg", import.meta.url)).toString("base64");
const photo = (id, photoID = uuid()) => ({ action: "add", id, photoID, minute: 60, dayOffset: 1, jpeg });
const invite = async (who, id) => (await shared(who, { action: "invite", id, reusable: true })).token;
const join = (who, token) => shared(who, { action: "join", token, name: "Friend" });
const profile = db.doc("users/" + uid), marker = db.doc("sharedDiaryDeletions/" + hash);
const directory = () => fetch(firestore + profile.path, { method: "PATCH",
  headers: { "Content-Type": "application/json", Authorization: "Bearer " + guest.idToken },
  body: JSON.stringify({ fields: { diaryBookIDs: { arrayValue: { values: [{ stringValue: id }] } } } }) });
await deletion(null, 401);
await deletion(guest, 400, { action: "deleteAccount", uid: owner.localId });
await deletion(guest, 400, { action: "deleteAlbum" });
await deletion(guest, 400, { action: "checkDeletion", uid });
const passwordAccount = await post(auth + "signUp?key=demo-test-key", {
  email: uuid() + "@example.com", password: uuid(), returnSecureToken: true,
});
assert.equal((await preflight(passwordAccount, 409)).error, "shared-account");
assert.equal((await deletion(passwordAccount, 409)).error, "shared-account");
await missing("sharedDiaryDeletions/" + key(passwordAccount.localId));
assert.equal((await directory()).status, 200);
await shared(owner, { ...create, id });
const token = await invite(owner, id);
await join(guest, token);
await join(peer, token);
await shared(guest, { ...create, id: owned });
const ownedToken = await invite(guest, owned);
await join(owner, ownedToken);
await shared(guest, photo(owned));
await shared(owner, { ...create, id: pending, friends: [{ uid, sourceID: id }, { uid: peer.localId, sourceID: id }] });
await profile.update({ legacy: "keep me" });
await db.doc("users/" + owner.localId).set({ diaryBookIDs: [id, owned] });

// A prior approval never authorizes a later deletion if the same UID has
// since joined a meetup or saved a legacy profile. Even guests can do so.
assert.deepEqual(await preflight(guest), { allowed: true });
await missing(marker.path);
await profile.update({ accountType: "REGISTERED" });
assert.equal((await preflight(guest, 409)).error, "shared-account");
assert.equal((await deletion(guest, 409)).error, "shared-account");
assert.equal((await profile.get()).get("accountType"), "REGISTERED");
await profile.update({ accountType: FieldValue.delete() });
for (const legacy of [db.doc("meetups/" + uuid() + "/participants/" + uid),
  db.doc("rooms/" + uuid() + "/members/" + uid), profile.collection("devices").doc("default"),
  profile.collection("relationships").doc(owner.localId)]) {
  await legacy.set({ uid });
  assert.equal((await preflight(guest, 409)).error, "shared-account");
  assert.equal((await deletion(guest, 409)).error, "shared-account");
  assert.deepEqual((await legacy.get()).data(), { uid });
  await missing(marker.path);
  await legacy.delete();
}
assert.deepEqual(await preflight(guest), { allowed: true });
assert.equal((await shared(guest, { action: "read", id: owned })).owner, uid);
console.log("PASS preflight and hard checks protect shared Firebase identities and existing diaries");

const mine = uuid(), other = uuid(), deleted = uuid();
await shared(guest, photo(id, mine));
await shared(guest, { action: "remove", id, photoID: deleted });
const book = await shared(owner, photo(id, other));
const scene = { hour: 1, dayOffset: 1, title: "Keep shared title", stickers: [], photoOrder: [mine, other],
  notes: [{ id: uuid(), body: "Mine", uid }] };
await shared(guest, { action: "edit", id, revision: book.revision, scene });
await shared(guest, { action: "setAvatar", avatar: { preset: "avatar-0" } });
const device = uuid();
await shared(guest, { action: "notifications", installation: device, device: {
  environment: "sandbox", locale: "ko", token: "12".repeat(32),
} });
await shared(owner, { action: "reportUser", id, targetUID: uid, reason: "spam" });
await shared(owner, { action: "blockUser", id, targetUID: uid });
await shared(guest, { action: "blockUser", id, targetUID: peer.localId });

// Simulate legacy membership missed by the client directory, a legacy history,
// and an interrupted deletion that must reject even still-valid credentials.
await db.doc("sharedDiaries/" + owned).update({ memberHashes: FieldValue.delete() });
await db.doc("sharedDiaryHistory/" + key(owner.localId)).update({ personHashes: FieldValue.delete() });
for (const name of ["sharedDiaries", "sharedDiaryHistory"]) {
  await db.doc("sharedDiaryMaintenance/" + name + "-v1").delete();
}
await marker.set({ startedAt: new Date() });
assert.equal((await directory()).status, 403);
await shared(guest, { ...create, id: uuid() }, 403);
await shared(guest, { action: "avatar" }, 403);
assert.deepEqual(await deletion(guest), { deleted: true });
assert.deepEqual(await deletion(guest), { deleted: true }); // lost success response
await preflight(guest, 401);
assert.ok((await marker.get()).get("expiresAt"));
assert.equal((await directory()).status, 403);
await shared(guest, { action: "inbox" }, 401);
assert.deepEqual((await profile.get()).data(), { legacy: "keep me" });
assert.deepEqual((await db.doc("users/" + owner.localId).get()).get("diaryBookIDs"), [id]);
await shared(owner, { action: "read", id: owned }, 410);
const retired = db.doc("sharedDiaries/" + owned);
assert.equal((await retired.collection("images").get()).empty, true);
assert.ok(!JSON.stringify((await retired.get()).data()).includes(hash));
await missing("sharedDiaryInvites/" + key(ownedToken));
for (const name of ["sharedDiaryQuotas", "sharedDiaryAvatars", "sharedDiaryHistory", "sharedDiaryBlocks"]) {
  await missing(name + "/" + hash);
}
await missing("sharedDiaryDevices/" + key(device));
for (const [name, field] of [["sharedDiaryReports", "parties"], ["sharedDiaryHistory", "personHashes"],
  ["sharedDiaryBlocks", "targets"], ["sharedDiaryActivity", "recipients"], ["sharedDiaries", "memberHashes"]]) {
  assert.equal((await db.collection(name).where(field, "array-contains", hash).get()).empty, true, name);
}
assert.equal((await db.collection("sharedDiaryActivity").where("actorHash", "==", hash).get()).empty, true);
assert.deepEqual((await db.doc("sharedDiaryRequests/" + pending).get()).get("recipients"), [peer.localId]);
const kept = await shared(owner, { action: "read", id });
assert.deepEqual(kept.members.map(m => m.uid), [owner.localId, peer.localId]);
assert.deepEqual(kept.photos.map(p => p.id), [other]);
assert.deepEqual(kept.scenes, [{ hour: 1, dayOffset: 1, title: scene.title, notes: [], stickers: [] }]);
for (const photoID of [mine, deleted]) await missing("sharedDiaries/" + id + "/images/" + photoID);
assert.equal((await shared(peer, { action: "image", id, photoID: other })).jpeg, jpeg);
await db.terminate();
console.log("PASS account deletion, guest identity, retries, stale writes, private data, moderation, peers and legacy migration");
