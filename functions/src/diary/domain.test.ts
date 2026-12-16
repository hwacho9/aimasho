import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { command, DiaryError, editScene, requireMember, type Snapshot } from "./domain.js";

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

function edit(scene = page, revision = 3) {
  const result = command({ action: "edit", id, scene, revision });
  if (result.action !== "edit") throw new Error("Not an edit");
  return result;
}

describe("diary API validation", () => {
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
});

describe("shared page invariants", () => {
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
