import { Timestamp } from "firebase-admin/firestore";
import { describe, expect, it } from "vitest";
import { command, hash } from "./domain.js";
import { nextHistory, visibleActivity } from "./history.js";

const diaryID = "diary";
const owner = { uid: "owner-id", name: "Owner" };
const friend = { uid: "friend-id", name: "Friend" };
const book = { owner: owner.uid, title: "Current title", members: [owner] };
const source = { ...book, title: "Private source", members: [owner, friend] };
const books = new Map([[diaryID, book], ["origin", source]]);
const pending = new Map([[diaryID, new Map([[friend.uid, Timestamp.fromMillis(120000)]])]]);
const sent = { diaryID, kind: "inviteSent", personHash: hash(friend.uid), sourceID: "origin", expiresAt: 120 } as const;
const note = { diaryID, kind: "note", personHash: hash(friend.uid), hour: 12, page: 1 } as const;
const photo = (id: string) => ({ diaryID, kind: "photo" as const, personHash: hash(friend.uid), photoIDs: [id] });

describe("in-app activity history", () => {
  it("takes the caller only from authentication", () => {
    expect(command({ action: "activity" })).toEqual({ action: "activity" });
    for (const extra of [{ id: diaryID }, { uid: owner.uid }, { token: "invite" }, { limit: 1 }]) {
      expect(() => command({ action: "activity", ...extra })).toThrow("invalid");
    }
  });

  it("bounds history by count, age and pending invitation lifetime", () => {
    const entries = nextHistory([], Array.from({ length: 55 }, () => note), 20);
    expect(entries).toHaveLength(50);
    expect(new Set(entries.map(item => item.id)).size).toBe(50);
    const latest = nextHistory(entries, [sent], 21);
    expect(latest).toHaveLength(50);
    expect(latest.slice(1)).toEqual(entries.slice(0, 49));
    expect(nextHistory(latest, [], 119)).toEqual(latest);
    expect(nextHistory(latest, [], 120)).toEqual(latest.slice(1));
    expect(nextHistory(latest, [], 20 + 30 * 86400)).toEqual([]);
    expect(JSON.stringify(latest)).not.toMatch(/owner-id|friend-id|Current title|Private source/);
  });

  it("shows the recipient only a current invitation preview and removes it after a response", () => {
    const incoming = { diaryID, kind: "inviteReceived", personHash: hash(owner.uid), expiresAt: 120 } as const;
    const [entry] = nextHistory([], [incoming], 20);
    expect(visibleActivity(entry, friend.uid, books, pending)).toEqual({
      id: entry.id, createdAt: 20, kind: incoming.kind, diaryID, title: book.title, person: owner.name, expiresAt: 120,
    });
    expect(visibleActivity(entry, friend.uid, books, new Map())).toBeUndefined();
    expect(visibleActivity(entry, "stranger", books, pending)).toBeUndefined();
    expect(nextHistory([entry], [{ kind: "clearIncoming", diaryID, personHash: hash(owner.uid) }], 21)).toEqual([]);
  });

  it("resolves an invited friend's display name only while the source confirms their connection", () => {
    const [entry] = nextHistory([], [sent], 20);
    const response = nextHistory([entry], [{ kind: "declined", diaryID, personHash: sent.personHash }], 21);
    expect(response).toHaveLength(1);
    expect(response[0].id).not.toBe(entry.id);
    expect(visibleActivity(response[0], owner.uid, books, new Map())).toEqual({
      id: response[0].id, createdAt: 21, kind: "declined", diaryID, title: book.title, person: friend.name,
    });
    const removed = new Map([[diaryID, book]]);
    expect(visibleActivity(response[0], owner.uid, removed, pending)).toBeUndefined();
    expect(visibleActivity(entry, owner.uid, removed, pending)).toBeUndefined();
    expect(visibleActivity(entry, owner.uid, books, new Map())).toBeUndefined();
  });

  it("only resolves names and UIDs of note authors for current peers", () => {
    const [entry] = nextHistory([], [note], 20);
    const joined = new Map([[diaryID, { ...book, members: [owner, friend] }]]);
    expect(visibleActivity(entry, owner.uid, joined, pending)).toEqual({
      id: entry.id, createdAt: 20, kind: "note", diaryID, title: book.title, person: friend.name, personUID: friend.uid,
      hour: 12, page: 1,
    });
    expect(visibleActivity(entry, owner.uid, books, pending)).toBeUndefined();
    expect(visibleActivity(entry, friend.uid, joined, pending)).toBeUndefined();
    expect(visibleActivity(entry, "stranger", joined, pending)).toBeUndefined();
    expect(visibleActivity(entry, owner.uid, new Map(), pending)).toBeUndefined();
  });

  it("groups consecutive photos per recipient in a fixed 90-second window", () => {
    const first = nextHistory([], [photo("a")], 10);
    const next = photo("b");
    const second = nextHistory(first, [next], 70);
    expect(second).toHaveLength(1);
    expect(second[0].id).not.toBe(first[0].id);
    expect(second[0].photoIDs).toEqual(["b", "a"]);
    // A peer who just joined receives only the new upload.
    expect(nextHistory([], [next], 70)[0].photoIDs).toEqual(["b"]);
    expect(nextHistory(second, [photo("c")], 100)).toHaveLength(1);
    expect(nextHistory(second, [photo("c")], 101)).toHaveLength(2);
    expect(nextHistory(second, [note, photo("c")], 80)).toHaveLength(3);
    expect(nextHistory(second, [{ ...photo("c"), diaryID: "elsewhere" }], 80)).toHaveLength(2);
    expect(nextHistory(second, [{ ...photo("c"), personHash: hash("another") }], 80)).toHaveLength(2);
  });

  it("targets the latest surviving photo, resolving the hour, count and author from the live diary", () => {
    const [entry] = nextHistory([], [photo("a"), photo("b"), photo("c")], 20);
    const a = { id: "a", uid: friend.uid, minute: 780 };
    const b = { id: "b", uid: friend.uid, minute: 105 };
    const c = { id: "c", uid: friend.uid, minute: 727 };
    const joined = new Map([[diaryID, { ...book, members: [owner, friend], photos: [b, c, a] }]]);
    const expected = { id: entry.id, createdAt: 20, kind: "photo", diaryID, title: book.title,
      person: friend.name, personUID: friend.uid };
    expect(visibleActivity(entry, owner.uid, joined, pending)).toEqual({
      ...expected, photoID: "c", hour: 12, photoCount: 3,
    });
    expect(visibleActivity(entry, friend.uid, joined, pending)).toBeUndefined();
    expect(visibleActivity(entry, "stranger", joined, pending)).toBeUndefined();
    expect(visibleActivity(entry, owner.uid, books, pending)).toBeUndefined();
    expect(visibleActivity(entry, owner.uid, new Map(), pending)).toBeUndefined();
    const current = joined.get(diaryID)!;
    current.photos = [a, { ...c, minute: 1439 }];
    expect(visibleActivity(entry, owner.uid, joined, pending)).toEqual({
      ...expected, photoID: "c", hour: 23, photoCount: 2,
    });
    current.photos = [a, { ...b, uid: owner.uid }];
    expect(visibleActivity(entry, owner.uid, joined, pending)).toEqual({ ...expected, photoID: "a", hour: 13 });
    current.photos = [];
    expect(visibleActivity(entry, owner.uid, joined, pending)).toBeUndefined();
  });
});
