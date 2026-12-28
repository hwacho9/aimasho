// Only loopback emulators. The APNs trigger never calls Apple under FUNCTIONS_EMULATOR.
import { randomUUID, createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";
const project = "demo-aimasho-e2e";
const endpoint = "http://127.0.0.1:5001/" + project + "/asia-northeast1/sharedDiary";
const base = "http://127.0.0.1:8080/v1/projects/" + project + "/databases/(default)/documents/";
const post = (url, body, token, multiDay = false) => fetch(url, { method: "POST", headers: {
  "Content-Type": "application/json", ...(token ? { authorization: "Bearer " + token } : {}),
  ...(multiDay ? { "X-Diary-Multi-Day": "1" } : {}),
}, body: JSON.stringify(body), signal: AbortSignal.timeout(20000) });
const account = async () => (await post("http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-test-key",
  { returnSecureToken: true })).json();
const uuid = () => randomUUID().toUpperCase();
const hash = value => createHash("sha256").update(value).digest("hex");
const [author, member, stranger] = await Promise.all([account(), account(), account()]);
const call = async (who, data, status = 200, multiDay = false) => {
  const resp = await post(endpoint, data, who?.idToken, multiDay);
  assert.equal(resp.status, status, data.action + " got " + resp.status);
  return resp.json();
};
const get = async (path, status = 200, token = "owner") => {
  const resp = await fetch(base + path, { headers: { authorization: "Bearer " + token } });
  assert.equal(resp.status, status);
  return (await resp.json()).fields;
};
const id = uuid(), installation = uuid();
const device = { token: "ab".repeat(32), locale: "ja", environment: "production" };
const registration = { action: "notifications", device, installation };
const path = "sharedDiaryDevices/" + hash(installation);
await call(null, registration, 401);
await call(member, { ...registration, uid: author.localId }, 400);
assert.deepEqual(await call(member, registration), { registered: true });
assert.equal((await get(path)).locale.stringValue, "ja");
assert.equal((await get(path)).multiDay, undefined);
await call(member, registration, 200, true);
assert.equal((await get(path)).multiDay.booleanValue, true);
assert.deepEqual(await call(member, { ...registration, device: { ...device, locale: "en" } }), { registered: true });
assert.equal((await get(path)).locale.stringValue, "en");
assert.equal((await get(path)).multiDay, undefined);
await get(path, 403, member.idToken);
await call(stranger, { ...registration, device: null });
assert.equal((await get(path)).owner.stringValue, hash(member.localId));
await call(author, { action: "create", id, title: "private", date: 1719123123, dayZone: "Asia/Tokyo", name: "a" });
const { token } = await call(author, { action: "invite", id, reusable: true });
const book = await call(member, { action: "join", token, name: "b" });
const note = { id: uuid(), uid: author.localId, body: "secret note", page: 0 };
const scene = { hour: 9, title: "", notes: [note], stickers: [] };
const edit = { action: "edit", id, revision: book.revision, scene };
const job = revision => "sharedDiaryActivity/" + id + "-" + revision;
await call(stranger, edit, 403);
const first = await call(author, edit);
await call(author, edit, 409);
const event = await get(job(first.revision));
assert.equal(event.kind.stringValue, "note");
assert.deepEqual(event.recipients.arrayValue.values, [{ stringValue: hash(member.localId) }]);
assert.ok(!JSON.stringify(event).includes("secret"));
await get(job(first.revision), 403, author.idToken);
scene.notes[0].body = "edit";
const second = await call(author, { ...edit, revision: first.revision });
await get(job(second.revision), 404);
scene.stickers.push({ id: uuid(), kind: "train", x: 0.1, y: 0.4 });
const third = await call(member, { ...edit, revision: second.revision });
assert.equal((await get(job(third.revision))).kind.stringValue, "sticker");
scene.stickers[0].x = 0.5;
const last = await call(member, { ...edit, revision: third.revision });
await get(job(last.revision), 404);
const jpeg = readFileSync(new URL("../../Aimasho/Resources/beach.jpg", import.meta.url)).toString("base64");
const add = { action: "add", id, photoID: uuid(), minute: 615, jpeg, place: "secret place" };
await call(stranger, add, 403);
const uploaded = await call(author, add);
const photo = await get(job(uploaded.revision));
assert.equal(photo.kind.stringValue, "photo");
assert.equal(photo.photoID.stringValue, add.photoID);
assert.equal(photo.hour.integerValue, "10");
assert.equal(photo.page.integerValue, "0");
assert.deepEqual(photo.recipients.arrayValue.values, [{ stringValue: hash(member.localId) }]);
assert.doesNotMatch(JSON.stringify(photo), /secret|private|jpeg/);
assert.equal((await call(author, add)).revision, uploaded.revision);
const batch = await call(author, { ...add, photoID: uuid(), minute: 672 });
await get(job(batch.revision), 404);
const retimed = await call(author, { action: "retime", id, photoID: add.photoID, minute: 723, place: "new" });
await get(job(retimed.revision), 404);
const removed = await call(author, { action: "remove", id, photoID: add.photoID });
await get(job(removed.revision), 404);
const solo = uuid();
await call(author, { action: "create", id: solo, title: "solo", date: 1719123123, dayZone: "Asia/Tokyo", name: "a" });
const alone = await call(author, { ...add, id: solo });
await get("sharedDiaryActivity/" + solo + "-" + alone.revision, 404);
console.log("PASS new photo push is per recipient and batch, excludes uploader, duplicates, edits and solo diaries");
await call(member, { ...registration, device: null });
await get(path, 404);
console.log("PASS diary activity registration, privacy, membership, new items, no repeats or moves, opt-out");

// Same clock hour, different calendar days. Exercise both client generations
// against the same live diary, including history pruning by a legacy read.
{
  const id = uuid();
  const modern = (user, body, status) => call(user, body, status, true);
  const read = { action: "read", id };
  await modern(author, { action: "create", id, title: "Midnight", date: 1798387020, dayZone: "Asia/Tokyo", name: "a" });
  const invitation = await modern(author, { action: "invite", id, reusable: true });
  await call(member, { action: "join", token: invitation.token, name: "b" });
  const photos = [57, 58, 32].map(minute => ({ action: "add", id, photoID: uuid(), minute, jpeg }));
  const today = { ...photos[2], dayOffset: 1 };
  await call(author, photos[0]);
  await modern(author, photos[1]);
  await call(author, today, 400);
  let current = await modern(author, today);
  assert.deepEqual(current.photos.map(p => [p.dayOffset ?? 0, p.minute]), [[0, 57], [0, 58], [1, 32]]);
  assert.deepEqual(await modern(member, read), current);
  const queued = await get("sharedDiaryActivity/" + id + "-" + current.revision);
  assert.equal(queued.dayOffset.integerValue, "1");
  assert.equal(queued.hour.integerValue, "0");
  assert.equal(queued.page.integerValue, "0");

  const yesterday = { hour: 0, title: "Yesterday", notes: [], stickers: [] };
  const next = { ...yesterday, dayOffset: 1, title: "Today", notes: [{ ...note, id: uuid() }] };
  current = await modern(author, { action: "edit", id, revision: current.revision, scene: yesterday });
  current = await modern(author, { action: "edit", id, revision: current.revision, scene: next });
  assert.deepEqual(current.scenes, [yesterday, next]);
  const old = await call(member, read);
  assert.deepEqual(old.photos.map(p => p.minute), [57, 58]);
  assert.deepEqual(old.scenes, [yesterday]);
  const history = async client => (await client(member, { action: "activity" })).items.filter(item => item.diaryID === id);
  const legacyFeed = await history(call);
  assert.deepEqual(legacyFeed.map(item => [item.kind, item.photoCount]), [["photo", 2]]);
  assert.deepEqual((await history(modern)).map(item => [item.kind, item.dayOffset ?? 0, item.hour]),
    [["note", 1, 0], ["photo", 1, 0], ["photo", 0, 0]]);

  const retime = { action: "retime", id, photoID: today.photoID, minute: 32 };
  await call(author, retime, 404);
  await call(author, { action: "remove", id, photoID: today.photoID }, 404);
  await call(author, { action: "deleteAlbum", id, revision: old.revision }, 409);
  // Never let an old owner invite someone to content their version cannot display.
  await call(author, { action: "invite", id, reusable: true }, 409);
  await call(author, { action: "inviteFriends", id, friends: [{ uid: stranger.localId, sourceID: solo }] }, 409);
  assert.ok((await modern(author, { action: "invite", id, reusable: true })).token);
  // Older clients interpret a filtered copy of their own upload as deletion of
  // the local original. Preserve that device's archive until it is upgraded.
  await call(author, read, 409);
  await call(author, { ...read, revision: 0 }, 409);
  const changed = { ...yesterday, title: "Changed on first day" };
  const edited = await call(member, { action: "edit", id, revision: old.revision, scene: changed });
  assert.deepEqual(edited.scenes, [changed]);
  assert.deepEqual((await modern(member, read)).scenes, [changed, next]);
  current = await modern(author, { ...retime, place: "Harbor" });
  assert.equal(current.photos[2].dayOffset, 1);
  assert.equal((await modern(author, { ...retime, dayOffset: -1 })).photos[0].dayOffset, -1);
  current = await modern(author, { ...retime, dayOffset: 0 });
  assert.deepEqual(current.photos.map(p => p.minute), [32, 57, 58]);
  assert.equal(current.photos[0].dayOffset, undefined);
  assert.deepEqual((await call(member, read)).photos, current.photos);
  await modern(author, { action: "deleteAlbum", id, revision: current.revision });
  console.log("PASS Midnight photos, scenes, history and pushes stay on their own day across shared and legacy clients");
}
