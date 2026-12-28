import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { Timestamp } from "firebase-admin/firestore";
import { describe, expect, it } from "vitest";
import { activityForEdit, activityForPhoto, activityPayload, canReceiveActivity } from "./activity.js";
import { chronologicalPhotos, command, editScene, hash, legacySnapshot, retimePhoto, type Snapshot } from "./domain.js";
import { nextHistory, visibleActivity } from "./history.js";

const uuid = () => randomUUID().toUpperCase();
const id = uuid(), author = "author", friend = "friend";
const jpeg = readFileSync(new URL("../../../Aimasho/Resources/beach.jpg", import.meta.url)).toString("base64");
const add = { action: "add", id, photoID: uuid(), minute: 32, jpeg };
const retime = { action: "retime", id, photoID: add.photoID, minute: 32 } as const;
const first = { hour: 0, notes: [], stickers: [], title: "Yesterday", pagePlaces: { 0: "Tokyo" } };
const second = { hour: 0, dayOffset: 1, notes: [], stickers: [], title: "Today" };
function book(): Snapshot {
  return { id, title: "Diary", dayZone: "Asia/Tokyo", date: 1_796_341_900, owner: author, revision: 1,
    members: [author, friend].map(uid => ({ uid, name: uid })), scenes: [first],
    photos: [{ id: uuid(), uid: author, minute: 57 }, { id: uuid(), uid: author, minute: 58 },
      { id: add.photoID, uid: author, dayOffset: 1, minute: 32 }] };
}

function edit(album: Snapshot, scene: unknown) {
  const change = command({ action: "edit", id, revision: album.revision, scene });
  if (change.action !== "edit") throw new Error("Not an edit");
  editScene(album, author, change);
}

describe("calendar days in a shared diary", () => {
  it("orders 00:32 on the next day after 00:57 and 00:58 and projects the base day for older clients", () => {
    const album = book();
    const [a, b, c] = album.photos;
    const earlier = { ...c, id: uuid(), minute: 1439, dayOffset: -1 };
    album.photos = [c, b, earlier, a].sort(chronologicalPhotos);
    expect(album.photos).toEqual([earlier, a, b, c]);
    album.scenes.push(second);
    expect(legacySnapshot(album)).toEqual({ ...album, photos: [a, b], scenes: [first] });
    expect(album.photos).toHaveLength(4);
    expect(album.scenes).toHaveLength(2);
  });

  it("accepts bounded signed day offsets separately from wall-clock minutes and hours", () => {
    for (const dayOffset of [-3_652_058, -1, 0, 1, 3_652_058]) {
      expect(command({ ...add, dayOffset })).toMatchObject({ minute: 32, dayOffset });
      expect(command({ ...retime, dayOffset })).toEqual({ ...retime, dayOffset });
      const album = book();
      edit(album, { ...second, dayOffset });
      expect(album.scenes).toHaveLength(dayOffset === 0 ? 1 : 2);
    }
    for (const dayOffset of [-3_652_059, 3_652_059, 1.2, NaN, Infinity, null, false, "1"]) {
      expect(() => command({ ...add, dayOffset })).toThrow("invalid");
      expect(() => command({ ...retime, dayOffset })).toThrow("invalid");
      expect(() => edit(book(), { ...second, dayOffset })).toThrow("invalid");
    }
  });

  it("keeps the same hour on successive days separate for titles, places and deletion", () => {
    const album = book();
    edit(album, second);
    const earlier = { ...second, dayOffset: -1, hour: 23, title: "Earlier" };
    edit(album, earlier);
    expect(album.scenes).toEqual([earlier, first, second]);
    edit(album, { ...second, title: "" });
    expect(album.scenes).toEqual([earlier, first]);
    edit(album, { hour: 0, notes: [], stickers: [], title: "Older client" });
    expect(album.scenes).toEqual([earlier, { ...first, title: "Older client" }]);
  });

  it("rejects cross-day orders and prunes only the source day when retiming to the same minute", () => {
    const album = book();
    const [a, b, c] = album.photos;
    const d = { ...c, id: uuid(), minute: 40 };
    album.photos.push(d);
    const yesterday = { ...first, photoOrder: [b.id, a.id] };
    edit(album, yesterday);
    edit(album, { ...second, photoOrder: [d.id, c.id] });
    expect(() => edit(album, { ...second, photoOrder: [c.id, a.id] })).toThrow("invalid");
    expect(retimePhoto(album, c, retime)).toBe(false);
    expect(c.dayOffset).toBe(1);
    expect(retimePhoto(album, c, { ...retime, dayOffset: 0 })).toBe(true);
    expect(c).not.toHaveProperty("dayOffset");
    expect(album.scenes).toEqual([yesterday, second]);
    expect(retimePhoto(album, c, { ...retime, dayOffset: -1 })).toBe(true);
    expect(c.dayOffset).toBe(-1);
  });

  it("counts only the selected day's photos when routing a push to a sheet", () => {
    const album = book();
    const [a, b, current] = album.photos;
    album.photos.splice(2, 0, { ...a, id: uuid() }, { ...b, id: uuid() });
    const event = activityForPhoto(album, current.id, [hash(friend)])!;
    expect(event).toMatchObject({ dayOffset: 1, hour: 0, page: 0 });
    expect(activityPayload(event, "ko")).toMatchObject({ dayOffset: 1, hour: 0, page: 0, photoID: current.id });
    expect(activityForPhoto(album, a.id, [hash(friend)])).not.toHaveProperty("dayOffset");
  });

  it("avoids sending routes that a legacy or newly reassigned device cannot open", () => {
    const album = book();
    const [a, , c] = album.photos;
    const today = activityForPhoto(album, c.id, [hash(friend)])!;
    const yesterday = activityForPhoto(album, a.id, [hash(friend)])!;
    const created = Timestamp.fromMillis(100);
    const old = { updatedAt: Timestamp.fromMillis(90) };
    expect(canReceiveActivity(old, yesterday, created)).toBe(true);
    expect(canReceiveActivity(old, today, created)).toBe(false);
    expect(canReceiveActivity({ ...old, multiDay: true }, today, created)).toBe(true);
    expect(canReceiveActivity({ updatedAt: Timestamp.fromMillis(101), multiDay: true }, today, created)).toBe(false);
  });

  it("compares notes on the destination day and routes note notifications to it", () => {
    const album = book();
    const scene = { ...second, notes: [{ id: uuid(), uid: author, body: "Here" }] };
    const event = activityForEdit(album, author, scene)!;
    expect(activityPayload(event, "en")).toMatchObject({ dayOffset: 1, hour: 0, page: 0 });
    album.scenes.push(scene);
    expect(activityForEdit(album, author, { ...scene, title: "New" })).toBeUndefined();
    const [entry] = nextHistory([], [{ ...event, personHash: hash(author) }], 50);
    expect(visibleActivity(entry, friend, new Map([[id, album]]), new Map())).toMatchObject({ dayOffset: 1, hour: 0 });
  });

  it("separates upload batches at midnight and resolves the day again after a move", () => {
    const album = book();
    const [a, b, c] = album.photos;
    const photo = { diaryID: id, kind: "photo" as const, personHash: hash(author), photoIDs: [a.id] };
    const items = nextHistory([], [photo, { ...photo, photoIDs: [b.id] },
      { ...photo, dayOffset: 1, photoIDs: [c.id] }], 50);
    expect(items.map(item => item.photoIDs)).toEqual([[c.id], [b.id, a.id]]);
    c.dayOffset = -2;
    const activity = visibleActivity(items[0], friend, new Map([[id, album]]), new Map());
    expect(activity).toMatchObject({ photoID: c.id, dayOffset: -2, hour: 0 });
  });

  it("preserves a visible photo in a legacy batch when its newer sibling changes days", () => {
    const album = book();
    const [a, , c] = album.photos;
    const books = new Map([[id, album]]);
    const [entry] = nextHistory([], [{ diaryID: id, kind: "photo", personHash: hash(author), photoIDs: [c.id, a.id] }], 50);
    const old = visibleActivity(entry, friend, books, new Map(), false);
    expect(old).toMatchObject({ photoID: a.id, hour: 0 });
    expect(old).not.toHaveProperty("photoCount");
    expect(visibleActivity(entry, friend, books, new Map())).toMatchObject({ photoID: c.id, photoCount: 2, dayOffset: 1 });
  });
});
