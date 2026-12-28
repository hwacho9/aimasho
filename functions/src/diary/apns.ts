import { sign } from "node:crypto";
import { connect } from "node:http2";
import { getFirestore, Timestamp } from "firebase-admin/firestore";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { hash, type StoredAlbum } from "./domain.js";
import { visibleRecipients } from "./moderation.js";
import { activityForPhoto, activityPayload, canReceiveActivity, type DiaryActivity, type DiaryDevice } from "./activity.js";

type Key = { keyID: string; teamID: string; privateKey: string };
type Environment = DiaryDevice["environment"];
const emulator = process.env.FUNCTIONS_EMULATOR === "true";
const cache = new Map<Environment, { jwt: string; issued: number }>();
const seconds = () => Math.floor(Date.now() / 1000);

export function issueToken(key: Key, issued: number) {
  const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const data = encode({ alg: "ES256", kid: key.keyID }) + "." + encode({ iss: key.teamID, iat: issued });
  const signature = sign("sha256", Buffer.from(data), { key: key.privateKey, dsaEncoding: "ieee-p1363" });
  return data + "." + signature.toString("base64url");
}

function bearer(environment: Environment) {
  const cached = cache.get(environment);
  if (cached && seconds() - cached.issued < 2700) return cached.jwt;
  // Bind the secret to the delivery function only. Deploying the diary API
  // independently should never prompt for, or require access to, a signing key.
  const credentials = JSON.parse(process.env.DIARY_APNS ?? "{}") as Partial<Record<Environment, Key>>;
  const key = credentials[environment];
  if (!key) return;
  const issued = seconds();
  const jwt = issueToken(key, issued);
  cache.set(environment, { issued, jwt });
  return jwt;
}

// Do not log device tokens, responses or signing material. Apple routes are fixed.
async function deliver(device: DiaryDevice, event: DiaryActivity, collapseID: string) {
  const jwt = bearer(device.environment);
  if (!jwt) return "skip";
  const host = device.environment === "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com";
  return new Promise<"sent" | "retry" | "unregister">((resolve) => {
    const session = connect("https://" + host);
    const finish = (result: "sent" | "retry" | "unregister") => {
      clearTimeout(timer);
      resolve(result);
      session.destroy();
    };
    const timer = setTimeout(() => finish("retry"), 8000);
    session.on("error", () => finish("retry"));
    const request = session.request({
      ":method": "POST", ":path": "/3/device/" + device.token,
      authorization: "bearer " + jwt,
      "apns-push-type": "alert", "apns-topic": "app.aimasho.diary",
      "apns-expiration": String(seconds() + 3600), "apns-collapse-id": collapseID,
    });
    let status = 0;
    let response = "";
    request.on("response", headers => { status = Number(headers[":status"]); });
    request.on("data", chunk => { response += chunk; });
    request.on("error", () => finish("retry"));
    request.on("end", () => {
      if (status === 200) return finish("sent");
      if (status === 410 || (status === 400 && response.includes("BadDeviceToken"))) return finish("unregister");
      console.warn("Diary push rejected", { status });
      finish("retry");
    });
    request.end(JSON.stringify(activityPayload(event, device.locale)));
  });
}

export const sendDiaryActivity = onDocumentCreated({
  document: "sharedDiaryActivity/{activityID}", region: "asia-northeast1", maxInstances: 5,
  secrets: emulator ? [] : ["DIARY_APNS"], retry: true, timeoutSeconds: 60,
}, async event => {
  if (!event.data || emulator) return;
  const db = getFirestore();
  const ref = event.data.ref;
  // Firestore can redeliver an event. Lease the job and retry only failed devices.
  const job = await db.runTransaction(async tx => {
    const snapshot = await tx.get(ref);
    if (!snapshot.exists) return;
    const data = snapshot.data() as DiaryActivity & { created: Timestamp; lease?: number; pending?: string[] };
    if (seconds() - data.created.seconds > 900) { tx.delete(ref); return; }
    if (data.lease && data.lease > seconds()) throw new Error("Diary push in progress");
    const book = (await tx.get(db.collection("sharedDiaries").doc(data.diaryID))).data() as StoredAlbum | undefined;
    if (!book || "deleted" in book) { tx.delete(ref); return; }
    const owners = await visibleRecipients(tx, book, book.members.map(m => hash(m.uid)).filter(id => data.recipients.includes(id)));
    if (!owners.length) { tx.delete(ref); return; }
    // The referenced photo may have moved or disappeared while the job was waiting.
    const alert = data.kind === "photo" ? activityForPhoto(book, data.photoID, owners) : data;
    if (!alert) { tx.delete(ref); return; }
    const devices = await tx.get(db.collection("sharedDiaryDevices").where("owner", "in", owners));
    tx.update(ref, { lease: seconds() + 65 });
    return { alert, created: data.created, devices: devices.docs.filter(doc => !data.pending || data.pending.includes(doc.id)) };
  });
  if (!job) return;
  const pending: string[] = [];
  await Promise.all(job.devices.map(async doc => {
    const device = doc.data() as DiaryDevice & { updatedAt: Timestamp };
    if (!canReceiveActivity(device, job.alert, job.created)) return;
    const result = seconds() - device.updatedAt.seconds > 90 * 86400
      ? "unregister" : await deliver(device, job.alert, ref.id);
    if (result === "retry") pending.push(doc.id);
    if (result === "unregister") {
      // A rotation on this device may already have supplied a replacement token.
      await doc.ref.delete({ lastUpdateTime: doc.updateTime }).catch(() => undefined);
    }
  }));
  if (!pending.length) { await ref.delete(); return; }
  await ref.update({ lease: 0, pending });
  throw new Error("Diary push will retry");
});
