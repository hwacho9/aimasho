import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  albumDeletion, command, DiaryError, editScene, prunePhotoOrder, requireMember, retimePhoto, updateAlbum, type Snapshot,
} from "./domain.js";

const uuid = () => randomUUID().toUpperCase();
const id = uuid();
const owner = "a";
const peer = "b";
const create = {
  action: "create", id, title: "横浜の休日", dayZone: "Asia/Tokyo", date: 1_796_341_900, name: "연우",
};
const jpeg = readFileSync(new URL("../../../Aimasho/Resources/beach.jpg", import.meta.url));
const add = { action: "add", id, photoID: uuid(), minute: 765, jpeg: jpeg.toString("base64") };
const note = { id: uuid(), uid: owner, body: "晴れ" };
const sticker = { id: uuid(), kind: "flower", x: 0.2, y: 0.5 };
const page = { hour: 12, title: "カフェ", notes: [note], stickers: [sticker] };

function book(): Snapshot {
  return { id, title: create.title, dayZone: create.dayZone, date: create.date, owner, revision: 3,
    photos: [], scenes: [page], members: [{ uid: owner, name: create.name }, { uid: peer, name: "ゆい" }] };
}

function edit(scene: unknown = page, revision = 3) {
  const result = command({ action: "edit", id, scene, revision });
  if (result.action !== "edit") throw new Error("Not an edit");
  return result;
}

describe("diary API validation", () => {
  it("accepts group links explicitly and only up to seven distinct friends from prior books", () => {
    const recipient = { uid: peer, sourceID: uuid() };
    const input = { ...create, friends: [recipient] };
    const extra = { action: "inviteFriends", id, friends: [recipient] };
    expect(command(input)).toEqual(input);
    expect(command(extra)).toEqual(extra);
    expect(() => command({ ...extra, owner })).toThrow(DiaryError);
    expect(() => command({ action: "inviteFriends", id })).toThrow(DiaryError);
    expect(command({ action: "invite", id, reusable: true })).toEqual({ action: "invite", id, reusable: true });
    for (const friends of [[], [recipient, recipient], [{ uid: peer }], [{ ...recipient, name: "Me" }],
      [{ ...recipient, uid: "" }], Array.from({ length: 8 }, (_, i) => ({ ...recipient, uid: String(i) }))]) {
      expect(() => command({ ...create, friends })).toThrow(DiaryError);
      expect(() => command({ ...extra, friends })).toThrow(DiaryError);
    }
    for (const input of [{ action: "inbox", uid: peer }, { action: "invite", id, reusable: "yes" },
      { action: "accept", id, name: " " }, { action: "accept", id, name: "Hana", uid: peer },
      { action: "decline", id, recipient: peer }]) {
      expect(() => command(input)).toThrow(DiaryError);
    }
  });

  it("accepts only the book ID and exact revision for a whole-album deletion", () => {
    const removal = { action: "deleteAlbum", id, revision: 3 };
    expect(command(removal)).toEqual(removal);
    for (const value of [{ id: "../other" }, { revision: -1 }, { revision: undefined }, { revision: 2.5 },
      { owner }, { uid: owner }, { title: "another album" }, { photoID: uuid() }]) {
      expect(() => command({ ...removal, ...value })).toThrow(DiaryError);
    }
  });

  it("validates album changes like creation and requires a snapshot revision", () => {
    const change = { action: "updateAlbum", id, revision: 3, title: "휴일", date: 1_790_000_000, dayZone: "Asia/Seoul" };
    expect(command({ ...change, title: "  휴일  " })).toEqual(change);
    for (const value of [{ revision: -1 }, { revision: undefined }, { revision: 1.5 }, { title: " " },
      { title: "雪".repeat(61) }, { date: 253_402_300_800 }, { date: "now" }, { dayZone: "Not/AZone" },
      { owner: peer }, { photos: [] }, { name: "change me" }, { id: "../other" }]) {
      expect(() => command({ ...change, ...value })).toThrow(DiaryError);
    }
  });

  it("validates album, photo and page places as bounded single-line names", () => {
    const change = { action: "updateAlbum", id, revision: 3, title: create.title, date: create.date, dayZone: create.dayZone };
    const retime = { action: "retime", id, photoID: add.photoID, minute: add.minute };
    const actions = [create, change, add, retime];
    for (const input of actions) expect(command(input)).not.toHaveProperty("place");
    for (const place of ["", "부산 해운대", "鎌倉 🌊", "e\u0301".repeat(80), "🇯🇵".repeat(64)]) {
      for (const input of actions) expect(command({ ...input, place })).toMatchObject({ place });
      expect(edit({ ...page, pagePlaces: { 0: place } }).scene.pagePlaces).toEqual(place ? { 0: place } : {});
    }
    for (const input of actions) {
      expect(command({ ...input, place: "　Café de la Mer \n" })).toMatchObject({ place: "Café de la Mer" });
      expect(() => command({ ...input, latitude: 1, longitude: 2 })).toThrow("invalid");
    }
    for (const place of [null, 42, { lat: 1, lon: 2 }, "a".repeat(81), "🇯🇵".repeat(65),
      "one\ntwo", "one\rtwo", "one\u0085two", "one\u2028two", "one\u2029two"]) {
      for (const input of actions) expect(() => command({ ...input, place })).toThrow("invalid");
      expect(() => edit({ ...page, pagePlaces: { 0: place } })).toThrow("invalid");
    }
  });

  it("accepts only canonical zero-based page keys for up to 200 photos in an hour", () => {
    expect(edit().scene).not.toHaveProperty("pagePlaces");
    expect(edit({ ...page, pagePlaces: {} }).scene.pagePlaces).toEqual({});
    expect(edit({ ...page, pagePlaces: { 0: " 山 ", 2: "  ", 49: "강" } }).scene.pagePlaces).toEqual({ 0: "山", 49: "강" });
    const all = Object.fromEntries(Array.from({ length: 50 }, (_, i) => [i, String(i)]));
    expect(edit({ ...page, pagePlaces: all }).scene.pagePlaces).toEqual(all);
    for (const pagePlaces of [null, false, "a", ["café"], { 50: "x" }, { "-1": "x" }, { "00": "x" },
      { "0.0": "x" }, { "+1": "x" }, { "1 ": "x" }, { ["__proto__"]: "x" }, { constructor: "x" }]) {
      expect(() => edit({ ...page, pagePlaces })).toThrow("invalid");
    }
  });

  it("accepts bounded Unicode graphemes and canonical UUIDs", () => {
    const name = "👩‍💻".repeat(30);
    expect(command({ ...create, name })).toEqual({ ...create, name });
    expect(() => command({ ...create, name: name + "ば" })).toThrow(DiaryError);
    expect(() => command({ ...create, title: "　" })).toThrow(DiaryError);
    expect(() => command({ ...create, title: "a".repeat(61) })).toThrow(DiaryError);
    expect(() => command({ ...create, dayZone: "Unrecognized/Zone" })).toThrow(DiaryError);
    expect(() => command({ ...create, id: "../other" })).toThrow(DiaryError);
    expect(() => command({ ...create, date: "125" })).toThrow(DiaryError);
  });

  it("rejects malformed requests or supplied membership, author and privilege fields", () => {
    for (const input of [null, [], {}, { ...add, uid: peer }, { ...create, members: [] },
      { action: "join", token: "bad", name: "x" }, { action: "invite", id, owner: peer },
      { action: "read", id, revision: -1 }, { action: "grant", id }]) {
      expect(() => command(input)).toThrow(DiaryError);
    }
  });

  it("only accepts a single invite token for a preview", () => {
    const preview = { action: "preview", token: "X_-".repeat(14) + "b" };
    expect(command(preview)).toEqual(preview);
    for (const value of [{ id }, { uid: peer }, { name: "x" }, { token: "short" },
      { token: preview.token + "x" }, { token: "/".repeat(43) }, { token: 1 }]) {
      expect(() => command({ ...preview, ...value })).toThrow(DiaryError);
    }
  });

  it("accepts only the caller's own icon or a book-scoped icon list", () => {
    expect(command({ action: "avatar" })).toEqual({ action: "avatar" });
    expect(command({ action: "avatars", id })).toEqual({ action: "avatars", id });
    for (const input of [{ action: "avatar", uid: peer }, { action: "avatar", id },
      { action: "avatars", id, uid: peer }, { action: "avatars", id: "../users" },
      { action: "setAvatar", avatar: null, uid: peer }, { action: "setAvatar" }]) {
      expect(() => command(input)).toThrow(DiaryError);
    }
    for (const avatar of [null, ...["avatar-0", "avatar-1", "avatar-2", "avatar-3", "sticker-sun",
      "sticker-camera", "sticker-cherry", "sticker-train", "sticker-heart", "sticker-shell",
      "sticker-soda", "sticker-flower"].map(preset => ({ preset }))]) {
      const input = { action: "setAvatar", avatar };
      expect(command(input)).toEqual(input);
    }
    for (const avatar of [false, [], {}, { preset: "avatar-4" }, { preset: "avatar-1", uid: peer },
      { preset: "sticker-unknown" }, { preset: "avatar-1", jpeg: null }, { url: "https://example.org/" }]) {
      expect(() => command({ action: "setAvatar", avatar })).toThrow(DiaryError);
    }
  });

  it("bounds avatar JPEGs to a 160px square and 24000 bytes in canonical base64", () => {
    // Solid gray JPEG. Twenty rows of twenty blocks, two zero bits per block.
    const square = Buffer.concat([
      Buffer.from("ffd8ffdb004300", "hex"), Buffer.alloc(64, 1), Buffer.from("ffc0000b0800a000a001011100", "hex"),
      Buffer.from("ffc400140001", "hex"), Buffer.alloc(16), Buffer.from("ffc400141001", "hex"), Buffer.alloc(16),
      Buffer.from("ffda0008010100003f00", "hex"), Buffer.alloc(100), Buffer.from("ffd9", "hex"),
    ]);
    const avatar = (jpeg: string) => ({ action: "setAvatar", avatar: { jpeg } });
    const valid = avatar(square.toString("base64"));
    expect(command(valid)).toEqual(valid);
    expect(() => command(avatar(valid.avatar.jpeg + "\n"))).toThrow(DiaryError);
    for (const offset of [5, 7]) {
      const wrongSize = Buffer.from(square);
      wrongSize.writeUInt16BE(159, square.indexOf(Buffer.from("ffc0", "hex")) + offset);
      expect(() => command(avatar(wrongSize.toString("base64")))).toThrow(DiaryError);
    }
    expect(() => command(avatar("not a JPEG"))).toThrow(DiaryError);
    expect(() => command(avatar(Buffer.alloc(24_001).toString("base64")))).toThrow("too-large");
  });

  it("keeps old notes, accepts normalized placements, and rejects incomplete or out-of-range data", () => {
    expect(edit().scene.notes).toEqual([note]);
    for (const value of [{ page: 0 }, { x: 0, y: 1 }, { x: 0.21, y: 0.67, page: 49 }]) {
      const notes = [{ ...note, ...value }];
      expect(edit({ ...page, notes }).scene.notes).toEqual(notes);
    }
    for (const value of [{ x: 0 }, { y: 0 }, { x: 0, y: 1.1 }, { x: -1, y: 0 }, { x: "0", y: 1 },
      { x: NaN, y: 0 }, { page: "1" }, { page: -1 }, { page: 50 }, { page: 1.5 }]) {
      expect(() => edit({ ...page, notes: [{ ...note, ...value }] })).toThrow(DiaryError);
    }
  });

  it("accepts ordinary recompressed JPEGs but rejects invalid, oversized and truncated data", () => {
    expect(command(add)).toEqual({ ...add, jpeg });
    for (const data of [jpeg.subarray(0, 100), Buffer.from("not an image"),
      Buffer.from("ffd8ffe0ffff0000000000000000ffd9", "hex"), Buffer.alloc(700_001)]) {
      expect(() => command({ ...add, jpeg: data.toString("base64") })).toThrow(DiaryError);
    }
    const huge = Buffer.from(jpeg);
    const marker = huge.findIndex((byte, i) => byte === 0xff && [0xc0, 0xc1, 0xc2].includes(huge[i + 1]));
    expect(marker).toBeGreaterThan(0);
    huge.writeUInt16BE(18_000, marker + 5);
    expect(() => command({ ...add, jpeg: huge.toString("base64") })).toThrow("too-large");
  });

  it("keeps independent capture minutes across the whole day", () => {
    for (const minute of [0, 730, 765, 779, 781, 1439]) {
      expect(command({ ...add, minute })).toMatchObject({ minute });
    }
    for (const minute of [-1, "60", 0.5, NaN, 1440]) {
      expect(() => command({ ...add, minute })).toThrow(DiaryError);
    }
  });

  it("validates page bounds, sticker vocabulary, coordinates, unique identities and note lengths", () => {
    for (const value of [{ hour: 24 }, { notes: [note, note] }, { stickers: [sticker, sticker] },
      { notes: [{ ...note, body: "字".repeat(57) }] }, { stickers: [{ ...sticker, kind: "???" }] },
      { stickers: [{ ...sticker, x: Infinity }] }, { stickers: [{ ...sticker, y: -0.1 }] },
      { stickers: Array.from({ length: 33 }, () => ({ ...sticker, id: uuid() })) }]) {
      expect(() => edit({ ...page, ...value })).toThrow(DiaryError);
    }
  });

  it("accepts only 2 to 200 distinct photo UUIDs when a scene specifies an order", () => {
    const ids = Array.from({ length: 200 }, uuid);
    expect(edit({ ...page, photoOrder: ids }).scene.photoOrder).toEqual(ids);
    for (const photoOrder of [null, "invalid", [], [id], [id, id], [id, "../other"], [id, { id: uuid() }], [...ids, uuid()]]) {
      expect(() => edit({ ...page, photoOrder })).toThrow(DiaryError);
    }
  });
});

describe("shared page invariants", () => {
  it("replaces a current owner-approved album with a private, retryable marker", () => {
    const current = book();
    expect(() => albumDeletion(current, peer, 3)).toThrow("forbidden");
    expect(() => albumDeletion(current, "outsider", 2)).toThrow("forbidden");
    expect(() => albumDeletion(current, owner, 2)).toThrow("conflict");
    expect(() => albumDeletion(undefined, owner, 3)).toThrow("forbidden");
    const deletion = albumDeletion(current, owner, 3);
    if (!deletion) throw new Error("Expected a new deletion");
    const { marker, members } = deletion;
    expect(members).toEqual([owner, peer]);
    const digest = expect.stringMatching(/^[a-f0-9]{64}$/);
    expect(marker).toEqual({ deleted: true, ownerHash: digest, memberHashes: [digest, digest] });
    expect(albumDeletion(marker, owner, 3)).toBeNull();
    expect(() => albumDeletion(marker, peer, 3)).toThrow("album-deleted");
    expect(() => albumDeletion(marker, "outsider", 3)).toThrow("forbidden");
    for (const uid of members) expect(() => requireMember(marker, uid)).toThrow("album-deleted");
    expect(() => requireMember(marker, "outsider")).toThrow("forbidden");
  });

  it("lets only the owner change album metadata at the current revision without touching content", () => {
    const current = book();
    current.photos.push({ id: uuid(), uid: peer, minute: 42 });
    const before = structuredClone(current);
    const metadata = { title: "서울", date: 1_790_000_000, dayZone: "Asia/Seoul" };
    const change = command({ action: "updateAlbum", id, revision: 3, ...metadata });
    if (change.action !== "updateAlbum") throw new Error("Not an album change");
    expect(() => updateAlbum(current, peer, change)).toThrow("forbidden");
    expect(() => updateAlbum(current, "outsider", { ...change, revision: 0 })).toThrow("forbidden");
    expect(() => updateAlbum(current, owner, { ...change, revision: 2 })).toThrow("conflict");
    expect(current).toEqual(before);
    expect(updateAlbum(current, owner, change)).toBe(true);
    expect(current).toEqual({ ...before, ...metadata });
    expect(updateAlbum(current, owner, change)).toBe(false);
  });

  it("keeps the place across older edits and clears it only on an explicit owner update", () => {
    const current = book();
    const legacy = { action: "updateAlbum", id, revision: 3, title: create.title, date: create.date, dayZone: create.dayZone } as const;
    const change = { ...legacy, place: "鎌倉駅" };
    expect(() => updateAlbum(current, peer, change)).toThrow("forbidden");
    expect(() => updateAlbum(current, owner, { ...change, revision: 2 })).toThrow("conflict");
    expect(current).not.toHaveProperty("place");
    expect(updateAlbum(current, owner, change)).toBe(true);
    expect(updateAlbum(current, owner, change)).toBe(false);
    expect(updateAlbum(current, owner, legacy)).toBe(false);
    expect(updateAlbum(current, owner, { ...legacy, title: "Weekend" })).toBe(true);
    expect(current.place).toBe("鎌倉駅");
    const clear = { ...legacy, title: current.title, place: "" };
    expect(() => updateAlbum(current, peer, clear)).toThrow("forbidden");
    expect(current.place).toBe("鎌倉駅");
    expect(updateAlbum(current, owner, clear)).toBe(true);
    expect(current).not.toHaveProperty("place");
    expect(updateAlbum(current, owner, clear)).toBe(false);
  });

  it("denies outsiders without revealing whether a diary exists", () => {
    expect(() => requireMember(book(), peer)).not.toThrow();
    expect(() => requireMember(book(), "not-a-member")).toThrow("forbidden");
    expect(() => requireMember(undefined, "not-a-member")).toThrow("forbidden");
  });

  it("requires an exact revision and protects other authors' contributions", () => {
    expect(() => editScene(book(), peer, edit(page, 2))).toThrow("conflict");
    for (const notes of [[], [{ ...note, body: "changed" }], [{ ...note, uid: peer }],
      [note, { ...note, id: uuid() }], [{ ...note, id: uuid() }]]) {
      expect(() => editScene(book(), peer, edit({ ...page, notes }))).toThrow("forbidden");
    }
  });

  it("allows each member to add a note and collaboratively decorate a scene", () => {
    const current = book();
    const next = { ...page, title: "ランチ", notes: [note, { id: uuid(), uid: peer, body: "친구" }], stickers: [] };
    editScene(current, peer, edit(next));
    expect(current.scenes).toEqual([next]);
  });

  it("preserves page places in legacy edits and accepts explicit moves and clearing at the current revision", () => {
    const current = book();
    const pagePlaces = { 0: "駅", 1: "海" };
    const scene = { ...page, pagePlaces };
    expect(() => editScene(current, peer, edit(scene, 2))).toThrow("conflict");
    expect(() => editScene(current, peer, edit({ ...scene, notes: [] }))).toThrow("forbidden");
    expect(current.scenes).toEqual([page]);
    editScene(current, peer, edit(scene));
    expect(current.scenes).toEqual([scene]);
    const empty = { hour: 12, notes: [], title: "", stickers: [] };
    editScene(current, owner, edit(empty));
    expect(current.scenes).toEqual([{ ...empty, pagePlaces }]);
    const moved = { ...empty, pagePlaces: { 0: "海" } };
    editScene(current, peer, edit(moved));
    expect(current.scenes).toEqual([moved]);
    editScene(current, peer, edit({ ...empty, pagePlaces: {} }));
    expect(current.scenes).toEqual([]);
    editScene(current, owner, edit({ ...page, pagePlaces: { 0: "　" } }));
    expect(current.scenes).toEqual([page]);
  });

  it("changes a photo's place independently, preserving old-client edits and pruning only the old layout", () => {
    const current = book();
    const first = { id: uuid(), uid: peer, minute: 721 };
    const second = { id: uuid(), uid: owner, minute: 745 };
    current.photos = [first, second];
    const scene = { hour: 12, notes: [], title: "", stickers: [], pagePlaces: { 0: "岸", 1: "浜" } };
    const order = { ...scene, photoOrder: [second.id, first.id] };
    editScene(current, owner, edit(order));
    const legacy = { action: "retime", id, photoID: first.id, minute: first.minute } as const;
    const set = { ...legacy, place: "海" };
    expect(retimePhoto(current, first, set)).toBe(true);
    expect(retimePhoto(current, first, set)).toBe(false);
    expect(retimePhoto(current, first, legacy)).toBe(false);
    expect(current.photos[0].place).toBe(set.place);
    expect(current.scenes).toEqual([order]);
    expect(retimePhoto(current, first, { ...legacy, minute: 780 })).toBe(true);
    expect(current.photos[0]).toMatchObject({ minute: 780, place: set.place });
    expect(current.scenes).toEqual([scene]);
    const clear = { ...legacy, minute: 780, place: "" };
    expect(retimePhoto(current, first, clear)).toBe(true);
    expect(retimePhoto(current, first, clear)).toBe(false);
    expect(current.photos[0]).not.toHaveProperty("place");
    prunePhotoOrder(current, second);
    expect(current.scenes).toEqual([scene]);
  });

  it("lets a peer arrange photos in one hour and keeps that order across legacy edits", () => {
    const current = book();
    const first = { id: uuid(), uid: owner, minute: 720 };
    const second = { id: uuid(), uid: peer, minute: 745 };
    const later = { id: uuid(), uid: owner, minute: 780 };
    current.photos = [first, second, { id: uuid(), uid: owner, minute: 779 }, later];
    const before = structuredClone(current);
    const photoOrder = [second.id, first.id];
    expect(() => editScene(current, peer, edit({ ...page, photoOrder }, 2))).toThrow("conflict");
    expect(() => editScene(current, peer, edit({ ...page, photoOrder, notes: [] }))).toThrow("forbidden");
    for (const id of [later.id, uuid()]) {
      expect(() => editScene(current, peer, edit({ ...page, photoOrder: [id, first.id] }))).toThrow("invalid");
    }
    expect(current).toEqual(before);
    editScene(current, peer, edit({ ...page, photoOrder }));
    expect(current).toEqual({ ...before, scenes: [{ ...page, photoOrder }] });
    const empty = { hour: page.hour, title: "", notes: [], stickers: [] };
    editScene(current, owner, edit(empty));
    expect(current.scenes).toEqual([{ ...empty, photoOrder }]);
    editScene(current, peer, edit({ ...empty, photoOrder: [first.id, second.id] }));
    expect(current.scenes[0].photoOrder).toEqual([first.id, second.id]);
  });

  it("prunes vanished slots, discarding only a scene with nothing left", () => {
    const current = book();
    const first = { id: uuid(), uid: owner, minute: 720 };
    const second = { id: uuid(), uid: peer, minute: 745 };
    const third = { id: uuid(), uid: peer, minute: 770 };
    current.photos = [first, second, third];
    const photoOrder = [second.id, first.id, third.id];
    editScene(current, owner, edit({ ...page, photoOrder }));
    prunePhotoOrder(current, first);
    expect(current.scenes).toEqual([{ ...page, photoOrder: [second.id, third.id] }]);
    prunePhotoOrder(current, second);
    expect(current.scenes).toEqual([page]);
    editScene(current, owner, edit({ hour: 12, title: "", notes: [], stickers: [], photoOrder: [second.id, first.id] }));
    prunePhotoOrder(current, second);
    expect(current.scenes).toEqual([]);
  });

  it("permits only the author to place, move, or unpin a note", () => {
    const current = book();
    const pinned = { ...note, page: 1, x: 0.5, y: 0.9 };
    const place = edit({ ...page, notes: [pinned] });
    expect(() => editScene(current, peer, place)).toThrow("forbidden");
    editScene(current, owner, place);
    for (const changed of [note, { ...pinned, x: 0.1 }, { ...pinned, y: 0.1 }, { ...pinned, page: 0 }]) {
      expect(() => editScene(current, peer, edit({ ...page, notes: [changed] }))).toThrow("forbidden");
    }
    editScene(current, peer, edit({ ...page, notes: [pinned], title: "ランチ" }));
    expect(current.scenes[0].notes).toEqual([pinned]);
    editScene(current, owner, edit(page));
    expect(current.scenes[0].notes).toEqual([note]);
  });

  it("removes completely empty pages after the author removes their last note", () => {
    const current = book();
    editScene(current, owner, edit({ ...page, title: "", notes: [], stickers: [] }));
    expect(current.scenes).toEqual([]);
  });
});
