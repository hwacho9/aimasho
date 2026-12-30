import { getFirestore, Timestamp, type Transaction } from "firebase-admin/firestore";
import { dayField, DiaryError, hash, hourKey, type Snapshot } from "./domain.js";
import { assertActive } from "./accountGuard.js";

const alerts = {
  ko: {
    photo: "친구가 사진을 추가했어요.",
    title: "일기 알림", note: "친구가 한마디를 남겼어요.", sticker: "친구가 스티커를 붙였어요.",
    both: "친구가 한마디와 스티커를 남겼어요.",
  },
  ja: {
    photo: "友だちが写真を追加しました。",
    title: "日記のお知らせ", note: "友達がひと言を残しました。", sticker: "友達がシールを貼りました。",
    both: "友達がひと言とシールを残しました。",
  },
  en: {
    photo: "A friend added a photo.",
    title: "Diary activity", note: "A friend left a note.", sticker: "A friend added a sticker.",
    both: "A friend added a note and a sticker.",
  },
};

export type DiaryDevice = {
  token: string; locale: keyof typeof alerts; environment: "sandbox" | "production";
};

type Registration = { action: "notifications"; installation: string; device: DiaryDevice | null };
type Scene = Snapshot["scenes"][number];

export function deviceCommand(input: unknown): Registration {
  const { action, installation, device } = (input ?? {}) as Partial<Registration>;
  if (action !== "notifications" || Object.keys(input as object).length !== 3 ||
      typeof installation !== "string" || !/^[0-9A-F]{8}-(?:[0-9A-F]{4}-){3}[0-9A-F]{12}$/.test(installation) ||
      !(device === null || (device && Object.keys(device).length === 3 &&
        typeof device.locale === "string" && Object.hasOwn(alerts, device.locale) &&
        (device.environment === "production" || device.environment === "sandbox") &&
        typeof device.token === "string" && /^(?:[0-9a-f]{2}){16,256}$/.test(device.token)))) {
    throw new DiaryError(400, "invalid");
  }
  return { action, installation, device };
}

// Neither registration nor opt-out accepts a recipient ID. The random installation ID
// survives APNs token changes. The same device can only be attached to one account.
export async function registerDevice(uid: string, { installation, device }: Registration, multiDay: boolean) {
  const db = getFirestore();
  const devices = db.collection("sharedDiaryDevices");
  const ref = devices.doc(hash(installation));
  const owner = hash(uid);
  await db.runTransaction(async tx => {
    await assertActive(tx, uid);
    const current = await tx.get(ref);
    if (!device) {
      if (current.get("owner") === owner) tx.delete(ref);
      return;
    }
    const existing = await tx.get(devices.where("owner", "==", owner).limit(9));
    const keep = existing.docs.filter(doc => doc.id !== ref.id)
      .sort((a,b) => b.get("updatedAt").toMillis() - a.get("updatedAt").toMillis());
    for (const [i, doc] of keep.entries()) {
      if (i >= 7 || doc.get("token") === device.token) tx.delete(doc.ref);
    }
    tx.set(ref, { ...device, owner, updatedAt: Timestamp.now(), ...(multiDay ? { multiDay: true } : {}) });
  });
  return { registered: device !== null };
}

export function activityForEdit(book: Snapshot, uid: string, next: Scene) {
  const previous = book.scenes.find(item => hourKey(item) === hourKey(next));
  const note = next.notes.find(item => item.uid === uid && !previous?.notes.some(old => old.id === item.id));
  const sticker = next.stickers.some(item => !previous?.stickers.some(old => old.id === item.id));
  if (!note && !sticker) return;
  const recipients = book.members.filter(m => m.uid !== uid).map(m => hash(m.uid));
  if (!recipients.length) return;
  return { diaryID: book.id, ...dayField(next.dayOffset), hour: next.hour, page: note?.page ?? 0, recipients,
    kind: note ? (sticker ? "both" : "note") : "sticker" } as const;
}

// Match DiaryBook's four-photo sheets. Manually arranged photos come first,
// followed by the remaining photos in the manifest's chronological order.
export function activityForPhoto(book: Snapshot, photoID: string, recipients: string[]) {
  if (!recipients.length) return;
  const photo = book.photos.find(item => item.id === photoID);
  if (!photo) return;
  const key = hourKey(photo);
  const order = book.scenes.find(scene => hourKey(scene) === key)?.photoOrder ?? [];
  const arranged = new Set(order);
  const remaining = book.photos.filter(item => hourKey(item) === key && !arranged.has(item.id));
  const index = arranged.has(photoID) ? order.indexOf(photoID) :
    order.length + remaining.findIndex(item => item.id === photoID);
  return { diaryID: book.id, photoID, ...dayField(photo.dayOffset), hour: Math.floor(photo.minute / 60),
    page: Math.floor(index / 4), recipients, kind: "photo" } as const;
}

export type EditActivity = NonNullable<ReturnType<typeof activityForEdit>>;
export type DiaryActivity = EditActivity | NonNullable<ReturnType<typeof activityForPhoto>>;

// The same account can have both old and new installations. An older one
// would silently navigate to the base day's page for another day's comment.
export function canReceiveActivity(device: { updatedAt: Timestamp; multiDay?: boolean },
  event: DiaryActivity, created: Timestamp) {
  return device.updatedAt.toMillis() <= created.toMillis() && (!event.dayOffset || device.multiDay === true);
}

export function queueDiaryActivity(tx: Transaction, event: DiaryActivity, revision: number, actor: string) {
  // Write alongside the validated revision. Never call APNs in a retried transaction.
  const ref = getFirestore().collection("sharedDiaryActivity").doc(event.diaryID + "-" + revision);
  tx.create(ref, { ...event, actorHash: hash(actor), created: Timestamp.now() });
}

export function activityPayload(event: DiaryActivity, language: DiaryDevice["locale"]) {
  const copy = alerts[language] ?? alerts.ja;
  return {
    aps: { alert: { title: copy.title, body: copy[event.kind] }, sound: "default", "thread-id": event.diaryID },
    diaryID: event.diaryID, ...dayField(event.dayOffset), hour: event.hour, page: event.page,
    ...(event.kind === "photo" ? { photoID: event.photoID } : {}),
  };
}
