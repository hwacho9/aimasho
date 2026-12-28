// Run as a standalone Node process after npm run build with the local Firestore emulator.
// Restrict HTTP/2 to the loopback emulator. APNs is replaced by an in-memory transport.
import assert from "node:assert/strict";
import { randomUUID, generateKeyPairSync } from "node:crypto";
import { EventEmitter } from "node:events";
import http2 from "node:http2";
import { syncBuiltinESMExports } from "node:module";

process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
process.env.FUNCTIONS_EMULATOR = "false";
const projectId = "demo-aimasho-e2e";
process.env.GCLOUD_PROJECT = projectId;
const { privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
process.env.DIARY_APNS = JSON.stringify({ production: { teamID: "TEST", keyID: "TEST",
  privateKey: privateKey.export({ format: "pem", type: "pkcs8" }).toString() } });
const sent = [];
const original = http2.connect;
http2.connect = (authority, ...rest) => {
  if (String(authority).startsWith("http://127.0.0.1:8080")) return original(authority, ...rest);
  assert.equal(String(authority), "https://api.push.apple.com");
  const session = new EventEmitter();
  session.destroy = () => {};
  session.request = headers => {
    const request = new EventEmitter();
    request.end = body => {
      assert.equal(headers["apns-topic"], "app.aimasho.diary");
      assert.match(headers.authorization, /^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
      const path = headers[":path"];
      sent.push({ path, data: JSON.parse(body) });
      request.emit("response", { ":status": path.endsWith("ff") ? 410 : 200 });
      request.emit("end");
    };
    return request;
  };
  return session;
};
syncBuiltinESMExports();
const { initializeApp, deleteApp } = await import("firebase-admin/app");
const { getFirestore, Timestamp } = await import("firebase-admin/firestore");
const { sendDiaryActivity } = await import("../lib/diary/apns.js");
const { hash } = await import("../lib/diary/domain.js");
const app = initializeApp({ projectId });
const db = getFirestore();
const id = randomUUID().toUpperCase();
const [author, receiver, removed] = [randomUUID(), randomUUID(), randomUUID()];
const refs = [];
function ref(collection, key) {
  const doc = db.collection(collection).doc(key);
  refs.push(doc);
  return doc;
}
try {
  const album = ref("sharedDiaries", id);
  const job = ref("sharedDiaryActivity", id + "-2");
  await album.set({ members: [{ uid: author }, { uid: receiver }] });
  const register = async (owner, token) => {
    const device = ref("sharedDiaryDevices", randomUUID());
    await device.set({ owner: hash(owner), token: token.repeat(32), locale: "ko", environment: "production",
      updatedAt: Timestamp.fromMillis(Date.now() - 10000) });
    return device;
  };
  await register(author, "aa");
  await register(removed, "bb");
  const valid = await register(receiver, "cc");
  const expired = await register(receiver, "ff");
  await job.create({ recipients: [hash(receiver), hash(removed)], diaryID: id, kind: "note",
    hour: 12, page: 1, created: Timestamp.now() });
  const event = { data: await job.get() };
  await sendDiaryActivity.run(event);
  await sendDiaryActivity.run(event);
  assert.deepEqual(sent.map(item => item.path).sort(), ["cc","ff"].map(t => "/3/device/" + t.repeat(32)));
  assert.ok(sent.every(({ data }) => data.diaryID === id && data.page === 1 && data.aps.alert.body.includes("한마디")));
  assert.ok(!(await expired.get()).exists && (await valid.get()).exists);
  assert.ok(!(await job.get()).exists);
  console.log("PASS simulated push delivery, topic, recipients, stale device removal and replay protection");

  sent.length = 0;
  const photoID = randomUUID().toUpperCase();
  await album.update({
    id, title: "Private diary", members: [{ uid: author, name: "Private friend" }, { uid: receiver }],
    photos: [{ id: photoID, uid: author, minute: 615, place: "Private place" }], scenes: [],
  });
  const photoJob = ref("sharedDiaryActivity", id + "-3");
  const photoAlert = { recipients: [hash(receiver), hash(removed)], diaryID: id, kind: "photo",
    photoID, hour: 10, page: 0, created: Timestamp.now() };
  await photoJob.create(photoAlert);
  const photoEvent = { data: await photoJob.get() };
  await sendDiaryActivity.run(photoEvent);
  await sendDiaryActivity.run(photoEvent);
  assert.deepEqual(sent.map(item => item.path), ["/3/device/" + "cc".repeat(32)]);
  const { aps, ...route } = sent[0].data;
  assert.deepEqual(route, { diaryID: id, photoID, hour: 10, page: 0 });
  assert.match(aps.alert.body, /사진/);
  const payload = JSON.stringify(sent[0].data);
  for (const secret of ["Private diary", "Private friend", "Private place", author, receiver, hash(receiver)]) {
    assert.ok(!payload.includes(secret));
  }
  assert.ok(!(await photoJob.get()).exists);
  console.log("PASS localized photo alert only reaches the active recipient once and carries a private route");

  const deletedJob = ref("sharedDiaryActivity", id + "-4");
  await deletedJob.create({ ...photoAlert, created: Timestamp.now() });
  // Another photo in the same hour must not make a deleted photo eligible for delivery.
  await album.update({ photos: [{ id: randomUUID().toUpperCase(), uid: author, minute: 615 }] });
  await sendDiaryActivity.run({ data: await deletedJob.get() });
  assert.equal(sent.length, 1);
  assert.ok(!(await deletedJob.get()).exists);
  console.log("PASS deleted photo does not cause a stale notification");

  const modern = await register(receiver, "dd");
  await modern.update({ multiDay: true });
  const nextDayJob = ref("sharedDiaryActivity", id + "-5");
  await nextDayJob.create({ ...photoAlert, created: Timestamp.now() });
  // The photo changed days between the original upload and push delivery.
  await album.update({ photos: [{ id: photoID, uid: author, minute: 32, dayOffset: 1 }] });
  sent.length = 0;
  await sendDiaryActivity.run({ data: await nextDayJob.get() });
  assert.deepEqual(sent.map(item => item.path), ["/3/device/" + "dd".repeat(32)]);
  assert.equal(sent[0].data.dayOffset, 1);
  assert.equal(sent[0].data.hour, 0);
  assert.ok(!(await nextDayJob.get()).exists);
  console.log("PASS Retimed photo push uses its live day and reaches only compatible devices");

  // A block can arrive after an activity is queued but before APNs delivery.
  const blockedJob = ref("sharedDiaryActivity", id + "-6");
  await blockedJob.create({ ...photoAlert, created: Timestamp.now() });
  await ref("sharedDiaryBlocks", hash(receiver)).set({
    blocked: [{ uid: author, name: "Friend" }], targets: [hash(author)],
  });
  sent.length = 0;
  await sendDiaryActivity.run({ data: await blockedJob.get() });
  assert.deepEqual(sent, []);
  assert.ok(!(await blockedJob.get()).exists);
  console.log("PASS a block suppresses pushes queued before it was applied");
} finally {
  await Promise.all(refs.map(doc => doc.delete()));
  await deleteApp(app);
}
