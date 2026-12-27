// Run with "npm run emulators:e2e" in another terminal. Every URL points to the
// demo project on loopback. No Admin SDK access or production credentials needed.
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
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
const create = { action: "create", id, title: "横浜の休日", date: 1797476400, dayZone: "Asia/Tokyo", name: "나",
  place: "横浜赤レンガ倉庫" };
const read = { action: "read", id };
const invite = { action: "invite", id };
const avatar = { action: "avatar" };
const avatars = { action: "avatars", id };
const ownerIcon = { preset: "sticker-sun" };
const peerIcon = { preset: "avatar-2" };
const setAvatar = avatar => ({ action: "setAvatar", avatar });
await call(null, avatar, 401);
await call(null, setAvatar(ownerIcon), 401);
assert.deepEqual(await call(owner, avatar), { avatar: null });
assert.deepEqual(await call(owner, setAvatar(ownerIcon)), { avatar: ownerIcon });
assert.deepEqual(await call(owner, avatar), { avatar: ownerIcon });
assert.deepEqual(await call(peer, avatar), { avatar: null });
await call(peer, { ...avatar, uid: owner.uid }, 400);
await call(peer, { ...setAvatar(null), uid: owner.uid }, 400);
await call(peer, setAvatar({ preset: "avatar-9" }), 400);
await call(peer, setAvatar({ jpeg: "not-a-jpeg" }), 400);
await call(null, create, 401);
await call({ token: "invalid" }, create, 401);
await call(owner, { ...create, place: "東京\n横浜" }, 400);
const initial = await call(owner, { ...create, place: "  " + create.place + "　" });
assert.equal(initial.place, create.place);
assert.equal(initial.owner, owner.uid);
assert.deepEqual(initial.members, [{ uid: owner.uid, name: create.name }]);
assert.deepEqual(await call(owner, avatars), { avatars: [{ uid: owner.uid, avatar: ownerIcon }] });
await call(outsider, avatars, 403);
await call(outsider, { ...avatars, id: uuid() }, 403);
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
await call(peer, avatars, 403);
console.log("PASS Preview shows only the title and invite status without joining, caching, or consuming");

const join = { action: "join", token: first.token, name: "ゆい" };
const accepted = await call(peer, join);
assert.equal(accepted.place, create.place);
assert.deepEqual(accepted.members.map(m => m.uid), [owner.uid, peer.uid]);
assert.deepEqual(await call(peer, setAvatar(peerIcon)), { avatar: peerIcon });
const bothIcons = { avatars: [{ uid: owner.uid, avatar: ownerIcon }, { uid: peer.uid, avatar: peerIcon }] };
for (const member of [owner, peer]) assert.deepEqual(await call(member, avatars), bothIcons);
await call(peer, { ...avatars, uid: outsider.uid }, 400);
assert.deepEqual(await call(peer, setAvatar(null)), { avatar: null });
assert.deepEqual(await call(peer, avatar), { avatar: null });
assert.deepEqual(await call(owner, avatars), {
  avatars: [{ uid: owner.uid, avatar: ownerIcon }, { uid: peer.uid, avatar: null }],
});
assert.deepEqual(await call(owner, read), accepted);
console.log("PASS Account-only icon updates, member-only lookups and reset without changing the book");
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

const groupID = uuid();
const friends = [peer, another].map(friend => ({ uid: friend.uid, sourceID: id }));
const group = { ...create, id: groupID, friends };
const inbox = { action: "inbox" };
const waitingFor = { action: "pending", id: groupID };
const accept = { action: "accept", id: groupID, name: "하루" };
const decline = { action: "decline", id: groupID };
const groupRead = { action: "read", id: groupID };
await call(outsider, group, 403);
await call(owner, { ...group, friends: [...friends, { uid: outsider.uid, sourceID: id }] }, 403);
await call(owner, { ...group, friends: [{ uid: peer.uid, sourceID: uuid() }] }, 403);
await call(owner, { ...group, friends: [{ uid: owner.uid, sourceID: id }] }, 403);
assert.deepEqual(await call(peer, inbox), { invitations: [] });
const fresh = await call(owner, group);
assert.deepEqual(fresh, { ...initial, id: groupID });
assert.deepEqual(await call(owner, group), fresh);
assert.deepEqual(await call(owner, waitingFor), { recipients: [peer.uid, another.uid] });
await call(peer, waitingFor, 403);
await call(peer, groupRead, 403);
await call(outsider, accept, 410);
await call(outsider, decline, 410);
assert.deepEqual(await call(outsider, inbox), { invitations: [] });
const invitations = (await call(peer, inbox)).invitations;
assert.equal(invitations.length, 1);
assert.ok(invitations[0].expiresAt > Date.now() / 1000);
assert.deepEqual(invitations[0], {
  id: groupID, title: create.title, sender: create.name, expiresAt: invitations[0].expiresAt,
});
assert.deepEqual((await call(another, inbox)).invitations, invitations);
const acceptedDirect = await call(peer, accept);
assert.equal(acceptedDirect.place, create.place);
assert.deepEqual(acceptedDirect.members[1], { uid: peer.uid, name: accept.name });
assert.deepEqual(await call(peer, accept), acceptedDirect);
assert.deepEqual(await call(peer, inbox), { invitations: [] });
assert.deepEqual(await call(owner, waitingFor), { recipients: [another.uid] });
await call(peer, waitingFor, 403);
const directPath = firestore + "sharedDiaryRequests/" + groupID;
assert.equal((await fetch(directPath, { headers: { Authorization: "Bearer " + another.token } })).status, 403);
const pendingRecord = await fetch(directPath, { headers: { Authorization: "Bearer owner" } });
assert.deepEqual(Object.keys((await pendingRecord.json()).fields).sort(), ["expiresAt", "recipients"]);
console.log("PASS Direct friend requests are atomic, private, authenticated and require recipient consent");

const extraID = uuid();
const extra = await call(owner, { ...create, id: extraID });
const send = { action: "inviteFriends", id: extraID, friends: [friends[0]] };
const extraPending = { action: "pending", id: extraID };
const extraRead = { action: "read", id: extraID };
const extraInvitation = async user => (await call(user, inbox)).invitations.find(item => item.id === extraID);
await call(null, send, 401);
await call(outsider, send, 403);
await call(owner, { ...send, friends: [{ uid: owner.uid, sourceID: id }] }, 403);
await call(owner, { ...send, friends: [...friends, { uid: outsider.uid, sourceID: id }] }, 403);
assert.deepEqual(await call(owner, extraPending), { recipients: [] });
assert.deepEqual(await call(owner, send), { recipients: [peer.uid] });
await call(peer, extraRead, 403);
// Shorten just this first batch on the emulator. A retry and a second batch
// must preserve the original deadline while granting new recipients 24 hours.
const extraPath = firestore + "sharedDiaryRequests/" + extraID;
const earlyExpiry = Math.floor(Date.now() / 1000) + 3600;
const shortened = await fetch(extraPath + "?updateMask.fieldPaths=expiresAt", {
  method: "PATCH", headers: { Authorization: "Bearer owner", "Content-Type": "application/json" },
  body: JSON.stringify({ fields: { expiresAt: { timestampValue: new Date(earlyExpiry * 1000).toISOString() } } }),
});
assert.equal(shortened.status, 200);
const both = { ...send, friends };
const repeated = await Promise.all([call(owner, both), call(owner, both)]);
for (const result of repeated) assert.deepEqual(result, { recipients: [peer.uid, another.uid] });
assert.equal((await extraInvitation(peer)).expiresAt, earlyExpiry);
assert.ok((await extraInvitation(another)).expiresAt > earlyExpiry);
assert.deepEqual(await call(owner, extraRead), extra);
await call(another, extraRead, 403);
await call(peer, { ...accept, id: extraID });
await call(peer, both, 403);
assert.deepEqual(await call(owner, both), { recipients: [another.uid] });
assert.equal(await extraInvitation(peer), undefined);
await call(another, { ...decline, id: extraID });
assert.deepEqual(await call(owner, extraPending), { recipients: [] });
const extraGuest = await account();
const extraLink = await call(owner, { ...invite, id: extraID });
const extraJoined = await call(extraGuest, { ...join, token: extraLink.token });
console.log("PASS Owners can add friends to existing diaries without renewing, duplicating or auto-accepting invitations");

const reusable = await call(owner, { action: "invite", id: groupID, reusable: true });
const redeem = { action: "join", token: reusable.token, name: "ともだち" };
await Promise.all([call(outsider, redeem), call(peer, redeem)]);
const newUsers = await Promise.all(Array.from({ length: 5 }, account));
await Promise.all([call(newUsers[0], redeem), call(newUsers[1], redeem)]);
assert.equal((await call(owner, groupRead)).members.length, 5);
assert.equal((await call(newUsers[2], { action: "preview", token: reusable.token })).redeemed, false);
await call(newUsers[2], redeem);
const lastSeat = await Promise.all([request(newUsers[3], redeem), request(newUsers[4], redeem)]);
assert.deepEqual(lastSeat.map(result => result.status).sort(), [200, 429]);
assert.equal((await call(owner, groupRead)).members.length, 7);
await call(owner, { ...send, id: groupID, friends: [{ uid: extraGuest.uid, sourceID: extraID }] }, 429);
assert.deepEqual(await call(owner, waitingFor), { recipients: [another.uid] });
await call(owner, { action: "deleteAlbum", id: extraID, revision: extraJoined.revision });
await call(owner, send, 410);
const full = await call(another, accept);
assert.equal(full.members.length, 8);
assert.deepEqual(await call(another, redeem), full);
await call(await account(), redeem, 429);
assert.deepEqual(await call(owner, waitingFor), { recipients: [] });
await call(owner, { action: "deleteAlbum", id: groupID, revision: full.revision });
await call(peer, redeem, 410);
console.log("PASS A shared link accepts several accounts, including concurrently, and preserves reserved seats");

const declinedID = uuid();
await call(owner, { ...group, id: declinedID });
assert.deepEqual(await call(peer, { ...decline, id: declinedID }), { declined: true, id: declinedID });
await call(peer, { ...accept, id: declinedID }, 410);
assert.deepEqual(await call(peer, inbox), { invitations: [] });
await call(owner, { action: "deleteAlbum", id: declinedID, revision: 1 });
assert.deepEqual(await call(another, inbox), { invitations: [] });
await call(another, { ...accept, id: declinedID }, 410);
console.log("PASS Declines and album deletion invalidate pending invitations");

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
const emptyPage = { hour: 12, title: "", notes: [], stickers: [] };
const order = { ...emptyPage, photoOrder: [photoID, next.photos[0].id] };
const arrange = { action: "edit", id, scene: order, revision: next.revision };
await call(outsider, arrange, 403);
const arranged = await call(another, arrange);
assert.deepEqual(arranged, { ...next, revision: next.revision + 1, scenes: [order] });
assert.deepEqual(await call(peer, read), arranged);
await call(owner, arrange, 409);
const legacy = await call(owner, { ...arrange, revision: arranged.revision, scene: emptyPage });
assert.deepEqual(legacy.scenes, [order]);
await call(another, remove, 403);
await call(another, retime, 403);
assert.deepEqual((await call(peer, { ...retime, minute: 766 })).scenes, [order]);
const retimed = await call(peer, retime);
assert.deepEqual(retimed.photos.map(p => p.minute), [730, 781]);
assert.deepEqual(retimed.scenes, []);
await call(peer, { ...arrange, revision: retimed.revision }, 400);
const restored = await call(peer, { ...retime, minute: add.minute });
assert.deepEqual((await call(peer, { ...arrange, revision: restored.revision })).scenes, [order]);
console.log("PASS Cross-device live update, JPEG bytes, independent minutes, ordering and author-only changes");

const avatarPath = "sharedDiaryAvatars/" + createHash("sha256").update(owner.uid).digest("hex");
for (const path of ["sharedDiaries/" + id, "sharedDiaries/" + id + "/images/" + photoID, avatarPath]) {
  const direct = await fetch(firestore + path, { headers: { Authorization: "Bearer " + peer.token } });
  assert.equal(direct.status, 403);
}
console.log("PASS Members cannot bypass the endpoint via direct Firestore reads");

const removed = await call(peer, remove);
assert.equal(removed.photos.length, 1);
assert.deepEqual(removed.scenes, []);
console.log("PASS Member-only photo arrangement, legacy edits and pruning on deletion or hour changes");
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

const metadata = { title: "부산 여행", date: 1_798_200_000, dayZone: "Asia/Seoul" };
const updateAlbum = { action: "updateAlbum", id, revision: decorated.revision, ...metadata };
await call(peer, updateAlbum, 403);
await call(outsider, updateAlbum, 403);
await call(owner, { ...updateAlbum, revision: decorated.revision - 1 }, 409);
await call(owner, { ...updateAlbum, title: "   " }, 400);
const renamed = await call(owner, updateAlbum);
assert.deepEqual(renamed, { ...decorated, ...metadata, revision: decorated.revision + 1 });
assert.equal(renamed.place, create.place);
await call(owner, updateAlbum, 409);
assert.deepEqual(await call(owner, { ...updateAlbum, revision: renamed.revision }), renamed);
assert.deepEqual(await call(peer, read), renamed);
assert.equal((await call(peer, preview)).title, metadata.title);
assert.ok((await call(peer, { ...image, photoID: renamed.photos[0].id })).jpeg === jpeg);
console.log("PASS Owner-only album title and date edits preserve photos, pages and membership");

const move = { ...updateAlbum, revision: renamed.revision, place: "광안리" };
await call(peer, move, 403);
await call(outsider, move, 403);
await call(owner, { ...move, place: "가".repeat(81) }, 400);
const moved = await call(owner, move);
assert.deepEqual(moved, { ...renamed, place: move.place, revision: renamed.revision + 1 });
assert.deepEqual(await call(another, read), moved);
assert.deepEqual(await call(owner, { ...move, revision: moved.revision }), moved);
await call(owner, { ...move, place: "" }, 409);
const clear = { ...move, revision: moved.revision, place: "" };
const cleared = await call(owner, clear);
assert.ok(!Object.hasOwn(cleared, "place"));
assert.equal(cleared.revision, moved.revision + 1);
assert.deepEqual(await call(peer, read), cleared);
assert.deepEqual(await call(owner, create), cleared);
assert.deepEqual(await call(owner, { ...clear, revision: cleared.revision }), cleared);
console.log("PASS Only the owner can set or clear a place, and legacy updates and delayed creates preserve it");

// Photo names travel with the author's photo. Page names belong to the hour
// until a client sends a revision-checked replacement for that hour.
const capture = { ...add, photoID: uuid(), minute: 960, place: "  鎌倉駅　" };
const label = { ...retime, photoID: capture.photoID, minute: capture.minute, place: "小町通り" };
await call(peer, { ...capture, place: { latitude: 1, longitude: 2 } }, 400);
const captured = await call(peer, capture);
assert.deepEqual(captured.photos.at(-1), { id: capture.photoID, minute: 960, uid: peer.uid, place: "鎌倉駅" });
await call(owner, label, 403);
await call(outsider, label, 403);
await call(peer, { ...label, place: "one\ntwo" }, 400);
const labeled = await call(peer, label);
assert.equal(labeled.revision, captured.revision + 1);
assert.equal(labeled.photos.at(-1).place, label.place);
assert.deepEqual(await call(peer, label), labeled);
assert.deepEqual(await call(peer, capture), labeled);
assert.deepEqual(await call(owner, read), labeled);
const other = { ...add, photoID: uuid(), minute: 969, place: " " };
const pair = await call(owner, other);
assert.ok(!Object.hasOwn(pair.photos.at(-1), "place"));
const atFour = { ...emptyPage, hour: 16 };
const pagePlaces = { 0: "鶴岡八幡宮", 1: "若宮大路" };
const layout = { ...atFour, pagePlaces, photoOrder: [other.photoID, capture.photoID] };
const namePages = { ...edit, revision: pair.revision, scene: layout };
await call(outsider, namePages, 403);
await call(peer, { ...namePages, scene: { ...layout, pagePlaces: { "01": "bad" } } }, 400);
const named = await call(another, namePages);
assert.deepEqual(named.scenes, [...cleared.scenes, layout]);
assert.deepEqual(await call(owner, read), named);
await call(peer, namePages, 409);
const oldClient = await call(owner, { ...namePages, revision: named.revision, scene: atFour });
assert.deepEqual(oldClient.scenes, named.scenes);
assert.doesNotMatch(JSON.stringify(await call(owner, { action: "activity" })), /小町通り|鶴岡八幡宮|若宮大路/);
const shifted = await call(peer, { ...retime, photoID: capture.photoID, minute: 1020 });
assert.equal(shifted.photos.at(-1).place, label.place);
assert.deepEqual(shifted.scenes.at(-1), { ...atFour, pagePlaces });
const unlabel = { ...label, minute: 1020, place: "" };
const unlabeled = await call(peer, unlabel);
assert.equal(unlabeled.revision, shifted.revision + 1);
assert.ok(!Object.hasOwn(unlabeled.photos.at(-1), "place"));
assert.deepEqual(await call(peer, unlabel), unlabeled);
const noPhotosAtFour = await call(owner, { ...remove, photoID: other.photoID });
assert.deepEqual(noPhotosAtFour.scenes.at(-1), { ...atFour, pagePlaces });
const noPlaces = await call(peer, { ...edit, revision: noPhotosAtFour.revision, scene: { ...atFour, pagePlaces: {} } });
assert.deepEqual(noPlaces.scenes, cleared.scenes);
assert.deepEqual(await call(another, read), noPlaces);
console.log("PASS Photo authors control names, legacy clients preserve places and explicit edits clear page names");

const simultaneous = { ...join, token: (await call(owner, invite)).token };
const nextUser = await account();
const results = await Promise.all([request(outsider, simultaneous), request(nextUser, simultaneous)]);
assert.deepEqual(results.map(result => result.status).sort(), [200, 410]);
assert.equal((await call(owner, read)).members.length, 4);
console.log("PASS Only one of two simultaneous invitation redemptions succeeds");

const stranger = results[0].status === 410 ? outsider : nextUser;
const finalBook = await call(peer, read);
const deletion = { action: "deleteAlbum", id, revision: finalBook.revision };
const unused = (await call(owner, invite)).token;
await call(null, deletion, 401);
await call(peer, { ...deletion, uid: owner.uid }, 400);
await call(peer, deletion, 403);
await call(stranger, deletion, 403);
await call(owner, { ...deletion, revision: renamed.revision }, 409);
assert.deepEqual(await call(peer, read), finalBook);
const anotherID = uuid();
const directory = user => firestore + "users/" + user.uid;
const headers = user => ({ Authorization: "Bearer " + user.token, "Content-Type": "application/json" });
const preserved = { displayName: { stringValue: "Do not replace" } };
const ids = values => ({ arrayValue: { values: values.map(stringValue => ({ stringValue })) } });
for (const user of [owner, peer]) {
  const profile = await fetch(directory(user), {
    method: "PATCH", headers: headers(user),
    body: JSON.stringify({ fields: { ...preserved, diaryBookIDs: ids([anotherID, id]) } }),
  });
  assert.equal(profile.status, 200);
}
const listening = request(peer, { ...read, revision: finalBook.revision });
await new Promise(resolve => setTimeout(resolve, 500));
const confirmation = { deleted: true, id };
assert.deepEqual(await call(owner, deletion), confirmation);
const ended = await listening;
assert.equal(ended.status, 410);
assert.deepEqual(await ended.json(), { error: "album-deleted" });
assert.deepEqual(await call(owner, deletion), confirmation);
for (const previous of [read, image, avatars, invite, add, updateAlbum, deletion]) {
  assert.deepEqual(await call(peer, previous, 410), { error: "album-deleted" });
  await call(stranger, previous, 403);
}
assert.deepEqual(await call(owner, create, 410), { error: "album-deleted" });
await call(stranger, create, 403);
await call(owner, read, 410);
await call(peer, preview, 410);
await call(stranger, { action: "preview", token: unused }, 410);
await call(stranger, { ...join, token: unused }, 410);
for (const user of [owner, peer]) {
  const profile = await fetch(directory(user), { headers: headers(user) });
  assert.deepEqual((await profile.json()).fields, { ...preserved, diaryBookIDs: ids([anotherID]) });
}
assert.equal((await fetch(directory(another), { headers: headers(another) })).status, 404);
assert.deepEqual(await call(owner, avatar), { avatar: ownerIcon });
console.log("PASS Owner-only album deletion invalidates links and listeners, prevents resurrection and prunes directories");
