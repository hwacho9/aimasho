// Run with "npm run emulators:e2e" in another terminal. Every URL points to the
// demo project on loopback. No Admin SDK access or production credentials needed.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";

const project = "demo-aimasho-e2e";
const endpoint = "http://127.0.0.1:5001/" + project + "/asia-northeast1/sharedDiary";
const auth = "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-test-key";
const firestore = "http://127.0.0.1:8080/v1/projects/" + project + "/databases/(default)/documents/";
const uuid = () => randomUUID().toUpperCase();
const id = uuid();
const jpeg = readFileSync(new URL("../../Aimasho/Resources/beach.jpg", import.meta.url)).toString("base64");

async function account() {
  const res = await fetch(auth, {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ returnSecureToken: true }),
  });
  const { localId, idToken } = await res.json();
  assert.ok(localId && idToken, "Auth emulator must be running");
  return { uid: localId, token: idToken };
}

async function request(user, body) {
  return fetch(endpoint, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(user && { Authorization: "Bearer " + user.token }) },
    body: JSON.stringify(body), signal: AbortSignal.timeout(45_000),
  });
}

async function call(user, body, expected = 200) {
  const res = await request(user, body);
  assert.equal(res.status, expected, body.action + " unexpected status " + res.status);
  return res.json();
}

const [owner, peer, another, outsider] = await Promise.all(Array.from({ length: 4 }, account));
const create = { action: "create", id, title: "横浜の休日", date: 1797476400, dayZone: "Asia/Tokyo", name: "나" };
const read = { action: "read", id };
const invite = { action: "invite", id };
await call(null, create, 401);
await call({ token: "invalid" }, create, 401);
const initial = await call(owner, create);
assert.equal(initial.owner, owner.uid);
assert.deepEqual(await call(owner, create), initial);
await call(outsider, create, 403);
await call(outsider, read, 403);
console.log("PASS Authenticated writes, idempotent creation and member-only reads");

const first = await call(owner, invite);
assert.match(first.token, /^[A-Za-z0-9_-]{43}$/);
assert.ok(first.expiresAt > Date.now() / 1000 && first.expiresAt <= Date.now() / 1000 + 86400);
const preview = { action: "preview", token: first.token };
const expected = {
  id, title: create.title, memberCount: 1, joined: false, redeemed: false, expiresAt: first.expiresAt,
};
await call(null, preview, 401);
await call(outsider, { ...preview, token: "Q".repeat(43) }, 410);
const visible = await request(peer, preview);
assert.equal(visible.status, 200);
assert.equal(visible.headers.get("cache-control"), "private, no-store");
assert.deepEqual(await visible.json(), expected);
assert.deepEqual(await call(owner, preview), { ...expected, joined: true });
assert.deepEqual(await call(owner, read), initial);
await call(peer, read, 403);
console.log("PASS Preview shows only the title and invite status without joining, caching, or consuming");

const join = { action: "join", token: first.token, name: "ゆい" };
const accepted = await call(peer, join);
assert.deepEqual(accepted.members.map(m => m.uid), [owner.uid, peer.uid]);
for (const member of [peer, owner]) {
  assert.deepEqual(await call(member, preview), { ...expected, memberCount: 2, joined: true, redeemed: true });
}
await call(outsider, preview, 410);
assert.deepEqual(await call(peer, join), accepted);
await call(peer, invite, 403);
await call(outsider, join, 410);
const alreadyJoined = { ...join, token: (await call(owner, invite)).token };
assert.deepEqual(await call(peer, alreadyJoined), accepted);
await call(outsider, alreadyJoined, 410);
const second = await call(owner, invite);
const trailing = await call(another, { ...join, token: second.token, name: "민지" });
assert.equal(trailing.members.length, 3);
await call(another, preview, 410);
console.log("PASS Owner-issued single-use invitations, retry and group membership");

const photoID = uuid();
const add = { action: "add", id, photoID, minute: 12 * 60 + 45, jpeg };
const image = { action: "image", id, photoID };
const retime = { action: "retime", id, photoID, minute: 13 * 60 + 1 };
const remove = { action: "remove", id, photoID };
await call(outsider, add, 403);
await call(peer, { ...add, uid: owner.uid }, 400);
const waiting = call(owner, { ...read, revision: trailing.revision });
await new Promise(resolve => setTimeout(resolve, 500));
const added = await call(peer, add);
assert.deepEqual(await waiting, added);
assert.deepEqual(added.photos, [{ id: photoID, minute: 765, uid: peer.uid }]);
assert.deepEqual(await call(peer, add), added);
assert.ok((await call(another, image)).jpeg === jpeg);
await call(outsider, image, 403);
await call(another, add, 403);
await call(owner, retime, 403);
await call(owner, remove, 403);
const next = await call(owner, { ...add, photoID: uuid(), minute: 12 * 60 + 10 });
assert.deepEqual(next.photos.map(p => p.minute), [730, 765]);
assert.deepEqual((await call(peer, retime)).photos.map(p => p.minute), [730, 781]);
console.log("PASS Cross-device live update, JPEG bytes, independent minutes, ordering and author-only changes");

for (const path of ["sharedDiaries/" + id, "sharedDiaries/" + id + "/images/" + photoID]) {
  const direct = await fetch(firestore + path, { headers: { Authorization: "Bearer " + peer.token } });
  assert.equal(direct.status, 403);
}
console.log("PASS Members cannot bypass the endpoint via direct Firestore reads");

const removed = await call(peer, remove);
assert.equal(removed.photos.length, 1);
assert.deepEqual(await call(peer, remove), removed);
assert.deepEqual(await call(peer, add), removed);
await call(peer, image, 404);
const late = uuid();
await call(another, { ...remove, photoID: late });
assert.deepEqual(await call(another, { ...add, photoID: late }), removed);
await call(another, { ...image, photoID: late }, 404);
console.log("PASS Deleted media stays absent after delayed requests, including remove-before-add");

const note = { id: uuid(), body: "海が見えた", uid: owner.uid };
const scene = { hour: 12, title: "海", notes: [note], stickers: [] };
const edit = { action: "edit", id, revision: removed.revision, scene };
const written = await call(owner, edit);
await call(peer, edit, 409);
const latest = { ...edit, revision: written.revision };
await call(peer, { ...latest, scene: { ...scene, notes: [] } }, 403);
await call(peer, { ...latest, scene: { ...scene, notes: [{ ...note, body: "tampered" }] } }, 403);
const placed = { ...note, x: 0.2, y: 0.95, page: 0 };
const pin = { ...latest, scene: { ...scene, notes: [placed] } };
await call(peer, pin, 403);
const pinned = await call(owner, pin);
assert.deepEqual(pinned.scenes[0].notes, [placed]);
for (const changed of [note, { ...placed, x: 0.5 }, { ...placed, page: 1 }]) {
  await call(peer, { ...edit, revision: pinned.revision, scene: { ...scene, notes: [changed] } }, 403);
}
const shared = {
  ...scene, stickers: [{ id: uuid(), kind: "shell", x: 0.6, y: 0.7 }],
  notes: [placed, { id: uuid(), uid: peer.uid, body: "다시 오자", x: 0.5, y: 0.8, page: 0 }],
};
const decorated = await call(peer, { ...edit, revision: pinned.revision, scene: shared });
assert.deepEqual(decorated.scenes, [shared]);
assert.deepEqual(await call(another, read), decorated);
assert.deepEqual(await call(owner, { ...read, revision: removed.revision }), decorated);
console.log("PASS Collaborative stickers and notes, revision conflict and protection against note tampering");

const simultaneous = { ...join, token: (await call(owner, invite)).token };
const nextUser = await account();
const results = await Promise.all([request(outsider, simultaneous), request(nextUser, simultaneous)]);
assert.deepEqual(results.map(result => result.status).sort(), [200, 410]);
assert.equal((await call(owner, read)).members.length, 4);
console.log("PASS Only one of two simultaneous invitation redemptions succeeds");
