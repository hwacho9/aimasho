// Run with npm run emulators:e2e. Only the loopback demo project is used.
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";

const project = "demo-aimasho-e2e";
const endpoint = "http://127.0.0.1:5001/" + project + "/asia-northeast1/sharedDiary";
const firestore = "http://127.0.0.1:8080/v1/projects/" + project + "/databases/(default)/documents/";
const auth = "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-test-key";
const uuid = () => randomUUID().toUpperCase();
const now = () => Math.floor(Date.now() / 1000);
const started = now();
const post = (url, body, user) => fetch(url, {
  method: "POST", signal: AbortSignal.timeout(45_000),
  headers: { "Content-Type": "application/json", ...(user && { Authorization: "Bearer " + user.idToken }) },
  body: JSON.stringify(body),
});
async function account() {
  const result = await post(auth, { returnSecureToken: true });
  assert.equal(result.status, 200);
  return result.json();
}
async function call(user, body, expected = 200) {
  const result = await post(endpoint, body, user);
  assert.equal(result.status, expected, body.action + " returned " + result.status);
  if (body.action === "activity") assert.equal(result.headers.get("cache-control"), "private, no-store");
  return result.json();
}
const activity = { action: "activity" };
async function feed(user, diaryID) {
  const response = await call(user, activity);
  assert.deepEqual(Object.keys(response), ["items"]);
  const { items } = response;
  assert.ok(Array.isArray(items) && items.length <= 50);
  assert.equal(new Set(items.map(item => item.id)).size, items.length);
  let last = now();
  for (const item of items) {
    assert.ok(typeof item.id === "string" && item.id.length > 0);
    assert.ok(Number.isInteger(item.createdAt) && item.createdAt >= started && item.createdAt <= last);
    last = item.createdAt;
  }
  return diaryID ? items.filter(item => item.diaryID === diaryID) : items;
}
// Exact field checks also detect accidental leakage of links, place, note text or raw recipient lists.
function check(items, expected) {
  const byPerson = (a, b) => (a.kind + a.person).localeCompare(b.kind + b.person);
  const values = items.map(({ id, createdAt, ...item }) => item);
  assert.deepEqual(values.sort(byPerson), [...expected].sort(byPerson));
}

const [owner, friend, other, stranger] = await Promise.all(Array.from({ length: 4 }, account));
const sourceID = uuid(), id = uuid();
await call(null, activity, 401);
await call(friend, { ...activity, uid: owner.localId }, 400);
await call(friend, { ...activity, id }, 400);
assert.deepEqual(await feed(stranger), []);
const source = { action: "create", id: sourceID, title: "Earlier", name: "Ren", date: 1797476400, dayZone: "Asia/Tokyo" };
await call(owner, source);
const { token } = await call(owner, { action: "invite", id: sourceID, reusable: true });
const join = { action: "join", token, name: "Yui" };
await call(friend, join);
const joined = await feed(owner, sourceID);
check(joined, [{ diaryID: sourceID, title: source.title, kind: "joined", person: join.name, personUID: friend.localId }]);
await call(friend, join);
assert.deepEqual(await feed(owner, sourceID), joined);
assert.deepEqual(await feed(friend, sourceID), []);
await call(other, { ...join, name: "Jun" });
console.log("PASS Authenticated activity is scoped to the caller and a link join is recorded once");

const target = { ...source, id, title: "우리의 일기", place: "Private place", name: "하늘" };
const label = { diaryID: id, title: target.title };
const friends = [friend, other].map(user => ({ uid: user.localId, sourceID }));
await call(owner, target);
const send = { action: "inviteFriends", id, friends };
await call(owner, send);
const sent = await feed(owner, id);
const received = await feed(friend, id);
const { invitations } = await call(friend, { action: "inbox" });
assert.equal(invitations.length, 1);
const { expiresAt } = invitations[0];
assert.ok(expiresAt > now());
check(sent, ["Yui", "Jun"].map(person => ({ ...label, kind: "inviteSent", person, expiresAt })));
for (const items of [received, await feed(other, id)]) {
  check(items, [{ ...label, kind: "inviteReceived", person: target.name, expiresAt }]);
}
await Promise.all([call(owner, send), call(owner, send)]);
assert.deepEqual(await feed(owner, id), sent);
assert.deepEqual(await feed(friend, id), received);
await call(friend, { action: "read", id }, 403);
const accept = { action: "accept", id, name: "바다" };
let book = await call(friend, accept);
await call(friend, accept);
assert.deepEqual(await feed(friend, id), []);
const accepted = { ...label, kind: "accepted", person: accept.name, personUID: friend.localId };
check(await feed(owner, id), [accepted, { ...label, kind: "inviteSent", person: "Jun", expiresAt }]);
const decline = { action: "decline", id };
await call(other, decline);
await call(other, decline, 410);
const declined = { ...label, kind: "declined", person: "Jun" };
check(await feed(owner, id), [accepted, declined]);
assert.deepEqual(await feed(other, id), []);
assert.deepEqual(await feed(stranger), []);
console.log("PASS Friend invitations appear on both sides once and turn into an owner-only response on acceptance or decline");

const note = { id: uuid(), uid: owner.localId, body: "Private note", page: 1 };
const scene = { hour: 11, title: "Private scene", notes: [note], stickers: [] };
const edit = { action: "edit", id, revision: book.revision, scene };
book = await call(owner, edit);
await call(owner, edit, 409);
const author = { ...label, person: target.name, personUID: owner.localId, hour: scene.hour };
const written = { ...author, kind: "note", page: note.page };
const afterNote = await feed(friend, id);
check(afterNote, [written]);
check(await feed(owner, id), [accepted, declined]);
note.body = "Corrected text";
book = await call(owner, { ...edit, revision: book.revision });
assert.deepEqual(await feed(friend, id), afterNote);
scene.stickers.push({ id: uuid(), kind: "shell", x: 0.5, y: 0.4 });
book = await call(friend, { ...edit, revision: book.revision });
const sticker = { ...label, kind: "sticker", person: accept.name, personUID: friend.localId, hour: scene.hour, page: 0 };
check(await feed(owner, id), [accepted, declined, sticker]);
scene.stickers[0].x = 0.3;
book = await call(friend, { ...edit, revision: book.revision });
scene.stickers.push({ id: uuid(), kind: "sun", x: 0.7, y: 0.5 });
scene.notes.push({ ...note, id: uuid(), page: 0 });
book = await call(owner, { ...edit, revision: book.revision });
check(await feed(friend, id), [written, { ...author, kind: "both", page: 0 }]);
check(await feed(owner, id), [accepted, declined, sticker]);
assert.deepEqual(await feed(other, id), []);
assert.deepEqual(await feed(stranger), []);
const key = createHash("sha256").update(friend.localId).digest("hex");
const history = firestore + "sharedDiaryHistory/" + key;
const direct = await fetch(history, { headers: { Authorization: "Bearer " + friend.idToken } });
assert.equal(direct.status, 403);
console.log("PASS Only peers see new notes, stickers and combined edits without content, repeats, or self notifications");

book = await call(owner, { action: "updateAlbum", id, revision: book.revision, title: "Renamed",
  date: target.date, dayZone: target.dayZone });
assert.deepEqual((await feed(friend, id)).map(item => item.title), ["Renamed", "Renamed"]);
await call(owner, { action: "deleteAlbum", id, revision: book.revision });
for (const user of [owner, friend, other]) assert.deepEqual(await feed(user, id), []);
assert.equal((await feed(owner, sourceID)).length, 2);

// Initial invitations issued inside create must also disappear when the owner deletes before acceptance.
const fresh = { ...target, id: uuid(), friends: [friends[0]] };
const created = await call(owner, fresh);
await call(owner, fresh);
assert.deepEqual((await feed(owner, fresh.id)).map(item => item.kind), ["inviteSent"]);
assert.deepEqual((await feed(friend, fresh.id)).map(item => item.kind), ["inviteReceived"]);
await call(owner, { action: "deleteAlbum", id: fresh.id, revision: created.revision });
for (const user of [owner, friend]) assert.deepEqual(await feed(user, fresh.id), []);
console.log("PASS History reflects the current title and never shows entries or pending invitations for deleted albums");

// The source diary has three members. A fourth joins between two uploads in one burst.
const jpeg = readFileSync(new URL("../../Aimasho/Resources/beach.jpg", import.meta.url)).toString("base64");
const add = { action: "add", id: sourceID, photoID: uuid(), minute: 14 * 60 + 59, jpeg };
const photo = { diaryID: sourceID, title: source.title, kind: "photo", person: source.name,
  personUID: owner.localId, photoID: add.photoID, hour: 14 };
async function assertPhotoPush(revision, photoID, recipients) {
  // The emulator leaves push jobs in Firestore instead of contacting Apple.
  const job = await fetch(firestore + "sharedDiaryActivity/" + sourceID + "-" + revision,
    { headers: { Authorization: "Bearer owner" } });
  assert.equal(job.status, 200);
  const { fields } = await job.json();
  assert.equal(fields.kind.stringValue, "photo");
  assert.equal(fields.photoID.stringValue, photoID);
  assert.deepEqual(fields.recipients.arrayValue.values.map(item => item.stringValue).sort(),
    recipients.map(user => createHash("sha256").update(user.localId).digest("hex")).sort());
}
await call(stranger, add, 403);
const firstPhoto = await call(owner, add);
await assertPhotoPush(firstPhoto.revision, add.photoID, [friend, other]);
const firstRow = await feed(friend, sourceID);
check(firstRow, [photo]);
check(await feed(other, sourceID), [photo]);
assert.deepEqual(await feed(stranger), []);
await call(stranger, { action: "image", id: sourceID, photoID: add.photoID }, 403);
assert.deepEqual(await call(owner, add), firstPhoto);
assert.deepEqual(await feed(friend, sourceID), firstRow);
await call(owner, { action: "retime", id: sourceID, photoID: add.photoID, minute: 15 * 60 + 1 });
assert.deepEqual(await feed(friend, sourceID), [{ ...firstRow[0], hour: 15 }]);
await call(stranger, { ...join, name: "Min" });
assert.deepEqual(await feed(stranger, sourceID), []);

// A later upload can have an earlier capture time. Group by upload order per recipient.
const second = { ...add, photoID: uuid(), minute: 9 * 60 + 30 };
const latest = { ...photo, photoID: second.photoID, hour: 9 };
const secondPhoto = await call(owner, second);
await assertPhotoPush(secondPhoto.revision, second.photoID, [stranger]);
const grouped = await feed(friend, sourceID);
check(grouped, [{ ...latest, photoCount: 2 }]);
assert.notEqual(grouped[0].id, firstRow[0].id);
check(await feed(stranger, sourceID), [latest]);
assert.ok((await feed(owner, sourceID)).every(item => item.kind !== "photo"));
await call(owner, second);
assert.deepEqual(await feed(friend, sourceID), grouped);
const remove = { action: "remove", id: sourceID, photoID: second.photoID };
await call(owner, remove);
await call(owner, second); // A delayed upload retry must not resurrect a deleted photo.
check(await feed(friend, sourceID), [{ ...photo, hour: 15 }]);
assert.deepEqual(await feed(stranger, sourceID), []);
await call(owner, { ...remove, photoID: add.photoID });
for (const user of [friend, other]) assert.deepEqual(await feed(user, sourceID), []);
console.log("PASS Photo pushes follow per-peer batches, history follows retimes and hides deleted photos and retries");
