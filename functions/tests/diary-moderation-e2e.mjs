// Loopback emulators only. No real user, push token, or photo is needed.
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";

const project = "demo-aimasho-e2e";
const endpoint = "http://127.0.0.1:5001/" + project + "/asia-northeast1/sharedDiary";
const db = "http://127.0.0.1:8080/v1/projects/" + project + "/databases/(default)/documents/";
const uuid = () => randomUUID().toUpperCase();
const hash = value => createHash("sha256").update(value).digest("hex");
const post = (url, data, token) => fetch(url, { method: "POST", headers: {
  "Content-Type": "application/json", "X-Diary-Multi-Day": "1", ...(token ? { authorization: "Bearer " + token } : {}),
}, body: JSON.stringify(data), signal: AbortSignal.timeout(25000) });
const account = async () => (await post("http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-test-key",
  { returnSecureToken: true })).json();
const call = async (who, body, status = 200) => {
  const response = await post(endpoint, body, who?.idToken);
  const result = await response.json();
  assert.equal(response.status, status, body.action + " " + JSON.stringify(result));
  return result;
};
const get = async (path, who, status = 200) => {
  const response = await fetch(db + path, { headers: { authorization: "Bearer " + (who?.idToken ?? "owner") } });
  assert.equal(response.status, status, path);
  return response.json();
};
const [alice, bob, claire, stranger] = await Promise.all([account(), account(), account(), account()]);
const id = uuid();
const create = { action: "create", id, title: "Private diary", date: 1719123123, dayZone: "Asia/Tokyo", name: "Alice" };
const block = { action: "blockUser", id, targetUID: bob.localId };
const report = { ...block, action: "reportUser", reason: "privacy", details: "  Please investigate  " };
const read = { action: "read", id };
const list = { action: "blockedUsers" };
await call(alice, create);
const { token } = await call(alice, { action: "invite", id, reusable: true });
await call(bob, { action: "join", token, name: "Bob" });
const book = await call(claire, { action: "join", token, name: "Claire" });
assert.equal(book.memberHashes, undefined);
await call(null, list, 401);
await call(stranger, block, 403);
await call(alice, { ...block, targetUID: alice.localId }, 400);
await call(stranger, report, 403);
await call(alice, { ...report, targetUID: stranger.localId }, 403);
await call(alice, { ...report, reason: "bad" }, 400);
await call(alice, { ...report, uid: stranger.localId }, 400);
assert.deepEqual(await call(alice, report), { reported: true });
const queue = await get("sharedDiaryReports?pageSize=1000");
const entry = queue.documents.find(doc => doc.fields.diaryID.stringValue === id);
assert.equal(entry.fields.status.stringValue, "pending");
assert.equal(entry.fields.reporterUID.stringValue, alice.localId);
assert.equal(entry.fields.targetUID.stringValue, bob.localId);
assert.equal(entry.fields.details.stringValue, "Please investigate");
assert.doesNotMatch(JSON.stringify(entry), /Private diary|Alice|Bob|jpeg/);
const reportPath = "sharedDiaryReports/" + entry.name.split("/").pop();
for (const user of [alice, bob]) await get(reportPath, user, 403);
assert.deepEqual(await call(alice, list), { blocked: [] });
console.log("PASS reports require actual co-membership, use the caller identity, and are private to operators");

const next = uuid();
const friends = [{ uid: alice.localId, sourceID: id }];
const invite = { ...create, id: next, name: "Bob", friends };
await call(bob, invite);
const link = await call(bob, { action: "invite", id: next, reusable: true });
const inbox = async () => (await call(alice, { action: "inbox" })).invitations;
assert.equal((await inbox()).length, 1);
const blocked = { blocked: [{ uid: bob.localId, name: "Bob" }] };
assert.deepEqual(await call(alice, block), blocked);
assert.deepEqual(await call(alice, block), blocked);
assert.deepEqual(await call(alice, list), blocked);
assert.deepEqual(await call(bob, list), { blocked: [] });
await get("sharedDiaryBlocks/" + hash(alice.localId), bob, 403);
assert.deepEqual(await inbox(), []);
assert.deepEqual((await call(bob, { action: "pending", id: next })).recipients, []);
for (const request of [
  { action: "preview", token: link.token }, { action: "join", token: link.token, name: "Alice" },
  { action: "accept", id: next, name: "Alice" },
]) assert.equal((await call(alice, request, 410)).error, "invalid-invite");
await call(bob, { ...invite, id: uuid() }, 403);
await call(alice, { ...create, id: uuid(), friends: [{ uid: bob.localId, sourceID: id }] }, 403);
const third = await call(claire, { ...create, id: uuid(), name: "Claire" });
const another = await call(claire, { action: "invite", id: third.id, reusable: true });
await call(bob, { action: "join", token: another.token, name: "Bob" });
await call(claire, { action: "inviteFriends", id: third.id, friends }, 403);
await call(alice, { action: "join", token: another.token, name: "Alice" }, 410);
console.log("PASS stale invitations, both directions, link re-entry and third-party group invitations are blocked");

const scene = { hour: 9, title: "", notes: [{ id: uuid(), uid: bob.localId, body: "Private note" }], stickers: [] };
const edit = { action: "edit", revision: book.revision, id, scene };
for (const body of [read, { ...read, revision: 0 }, { action: "avatars", id }, { action: "image", id, photoID: uuid() }, edit]) {
  assert.equal((await call(alice, body, 410)).error, "blocked");
}
assert.deepEqual(await call(bob, read), book);
await call(alice, { action: "setAvatar", avatar: { preset: "avatar-1" } });
const aliceIcon = async who => (await call(who, { action: "avatars", id })).avatars.find(m => m.uid === alice.localId).avatar;
assert.equal(await aliceIcon(bob), null);
assert.deepEqual(await aliceIcon(claire), { preset: "avatar-1" });
const edited = await call(bob, edit);
assert.deepEqual(await call(claire, read), edited);
const job = await get("sharedDiaryActivity/" + id + "-" + edited.revision);
assert.deepEqual(job.fields.recipients.arrayValue.values, [{ stringValue: hash(claire.localId) }]);
assert.deepEqual((await call(alice, { action: "activity" })).items, []);
assert.ok((await call(claire, { action: "activity" })).items.some(item => item.diaryID === id && item.kind === "note"));
assert.deepEqual(await call(alice, { action: "unblockUser", targetUID: bob.localId }), { blocked: [] });
assert.deepEqual(await call(alice, read), edited);
assert.deepEqual(await call(alice, list), { blocked: [] });
assert.equal((await call(alice, { action: "preview", token: link.token })).title, invite.title);
console.log("PASS blocked diaries are inaccessible to the blocker, activities and push filtered, other participants preserved, unblock restores access");

// Two invitees block each other *after* receiving an invitation from an unrelated
// owner. Neither has joined yet, so both visible invitations must be actionable.
const pair = { ...create, name: "Claire", friends: [...friends, { uid: bob.localId, sourceID: id }] };
const offered = uuid(), declined = uuid();
for (const id of [offered, declined]) await call(claire, { ...pair, id });
await call(alice, block);
await call(claire, { ...pair, id: uuid() }, 403);
const reservations = async id => (await call(claire, { action: "pending", id })).recipients;
assert.deepEqual(await reservations(offered), [alice.localId, bob.localId]);
for (const who of [alice, bob]) {
  const { invitations } = await call(who, { action: "inbox" });
  assert.ok(invitations.some(invite => invite.id === offered));
}
await call(alice, { action: "decline", id: declined });
assert.deepEqual(await reservations(declined), [bob.localId]);
await call(bob, { action: "accept", id: offered, name: "Bob" });
assert.deepEqual(await reservations(offered), []);
assert.ok(!(await inbox()).some(invite => invite.id === offered));
assert.ok(!(await call(alice, { action: "activity" })).items.some(item => item.diaryID === offered));
assert.ok(!(await call(claire, { action: "activity" })).items.some(item =>
  item.diaryID === offered && item.kind === "inviteSent"));
await call(alice, { action: "accept", id: offered, name: "Alice" }, 410);
console.log("PASS existing invitations remain actionable until the first blocked guest joins and releases the other seat");
