import { randomUUID } from "node:crypto";
import { describe, expect, it } from "vitest";
import { activityForEdit, activityForPhoto, activityPayload, deviceCommand, type DiaryDevice } from "./activity.js";
import { hash, type Snapshot } from "./domain.js";

const uuid = () => randomUUID().toUpperCase();
const note = { uid: "peer", body: "private message", id: uuid(), page: 1 };
const sticker = { id: uuid(), kind: "train", x: 0.2, y: 0.3 };
const before = { hour: 9, title: "private", notes: [note], stickers: [sticker] };
const book: Snapshot = { id: uuid(), owner: "owner", date: 2, revision: 4, title: "private album", dayZone: "Asia/Tokyo",
  place: "private place",
  members: ["owner", "peer", "friend"].map(uid => ({ uid, name: uid })), photos: [], scenes: [before] };
const device: DiaryDevice = { token: "ab".repeat(32), locale: "ja", environment: "production" };
const setup = { action: "notifications", installation: uuid(), device };

describe("diary notifications", () => {
  it("binds device settings only to authenticated callers and validates the APNs destination", () => {
    for (const locale of ["ja", "ko", "en"]) {
      const registration = { ...setup, device: { ...device, locale } };
      expect(deviceCommand(registration)).toEqual(registration);
    }
    expect(deviceCommand({ ...setup, device: null }).device).toBeNull();
    for (const invalid of [{ ...setup, uid: "peer" }, { ...setup, installation: "a/b" },
      ...[{ locale: "fr" }, { token: "fake" }, { token: "a".repeat(65) }, { environment: "localhost" },
        { uid: "owner" }, { topic: "other" }].map(change => ({ ...setup, device: { ...device, ...change } }))]) {
      expect(() => deviceCommand(invalid)).toThrow();
    }
  });

  it("localizes each alert for English devices without exposing diary content", () => {
    const extra = { ...note, id: uuid() };
    const mark = { ...sticker, id: uuid() };
    for (const [notes, stickers, body] of [
      [[extra], [], "A friend left a note."],
      [[], [mark], "A friend added a sticker."],
      [[extra], [mark], "A friend added a note and a sticker."],
    ] as const) {
      const activity = activityForEdit(book, "peer", { ...before, notes: [...notes], stickers: [...stickers] })!;
      expect(JSON.stringify(activity)).not.toContain("private");
      const payload = activityPayload(activity, "en");
      expect(payload.aps.alert).toEqual({ title: "Diary activity", body });
      expect(payload.diaryID).toEqual(book.id);
      expect(JSON.stringify(payload)).not.toMatch(/private|owner|peer|recipients/);
    }
  });

  it("localizes photo pushes and exposes only the route and a generic notification", () => {
    const photos = Array.from({ length: 5 }, (_, i) => ({ id: uuid(), minute: 1080 + i, uid: "peer" }));
    const photoID = photos[0].id;
    const album = { ...book, photos,
      scenes: [{ ...before, hour: 18, photoOrder: photos.slice(1).map(item => item.id) }] };
    const event = activityForPhoto(album, photoID, [hash("owner")])!;
    expect(activityForPhoto(album, photoID, [])).toBeUndefined();
    expect(activityForPhoto(album, uuid(), [hash("owner")])).toBeUndefined();
    expect(activityForPhoto({ ...album, scenes: [] }, photoID, [hash("owner")])?.page).toBe(0);
    for (const [locale, word] of [["ko", "사진"], ["ja", "写真"], ["en", "photo"]] as const) {
      const { aps, ...route } = activityPayload(event, locale);
      expect(aps.alert.body).toContain(word);
      expect(route).toEqual({ diaryID: book.id, photoID, hour: 18, page: 1 });
    }
  });

  it("skips moves, deletes, edits, own-only books and title changes", () => {
    expect(activityForEdit(book, "peer", { ...before, pagePlaces: { 0: "private page place" } })).toBeUndefined();
    expect(activityForEdit(book, "peer", { ...before, title: "new", notes: [{ ...note, body: "updated" }],
      stickers: [{ ...sticker, x: 0.6 }] })).toBeUndefined();
    expect(activityForEdit(book, "peer", { ...before, notes: [], stickers: [] })).toBeUndefined();
    expect(activityForEdit({ ...book, members: [book.members[1]] }, "peer", { ...before, hour: 12 })).toBeUndefined();
  });

  it("combines simultaneous additions, targets existing peers and keeps content off lock screens", () => {
    const extra = { ...note, id: uuid(), page: 2 };
    const scene = { ...before, notes: [note, extra], stickers: [sticker, { ...sticker, id: uuid() }] };
    const activity = activityForEdit(book, "peer", scene)!;
    expect(activity.recipients).toEqual([hash("owner"), hash("friend")]);
    expect(activity.kind).toBe("both");
    expect(activity.page).toBe(2);
    const payload = activityPayload(activity, "ja");
    expect(payload.aps.alert.body).toContain("ひと言");
    expect(payload.aps.alert.body).toContain("シール");
    expect(JSON.stringify(payload)).not.toMatch(/private|owner|peer|friend|recipients/);
    expect(activityPayload(activity, "ko").aps.alert.body).toContain("스티커");
    expect(activityForEdit(book, "peer", { ...before, notes: [extra] })?.kind).toBe("note");
    expect(activityForEdit(book, "peer", { ...before, stickers: [{ ...sticker, id: uuid() }] })?.kind).toBe("sticker");
  });
});

it("signs APNs tokens using Apple's ES256 format without exporting the key", async () => {
  const { generateKeyPairSync, verify } = await import("node:crypto");
  const { issueToken } = await import("./apns.js");
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const encoded = privateKey.export({ format: "pem", type: "pkcs8" }).toString();
  const [header, claims, sig] = issueToken({ teamID: "TEAM", keyID: "KEY", privateKey: encoded }, 123).split(".");
  expect(JSON.parse(Buffer.from(header, "base64url").toString())).toEqual({ alg: "ES256", kid: "KEY" });
  expect(JSON.parse(Buffer.from(claims, "base64url").toString())).toEqual({ iss: "TEAM", iat: 123 });
  expect(verify("sha256", Buffer.from(header + "." + claims), { key: publicKey, dsaEncoding: "ieee-p1363" },
    Buffer.from(sig, "base64url"))).toBe(true);
});
