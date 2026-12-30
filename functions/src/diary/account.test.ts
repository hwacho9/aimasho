import { describe, expect, it, vi } from "vitest";
import { deleteDiaryAccount, requireDeletionAuth, validateDeletionRequest, withdrawMember } from "./account.js";
import { hash, type Snapshot } from "./domain.js";

const auth = vi.hoisted(() => ({ verifyIdToken: vi.fn(), deleteUser: vi.fn() }));
const lookup = vi.hoisted(() => vi.fn());
vi.mock("firebase-admin/auth", () => ({ getAuth: () => auth }));
vi.mock("firebase-admin/firestore", async importOriginal => ({
  ...await importOriginal<typeof import("firebase-admin/firestore")>(),
  getFirestore: () => ({ collection: () => ({ where: lookup }) }),
}));
vi.mock("firebase-functions/v2/https", () => ({ onRequest: (_options: unknown, handler: unknown) => handler }));

const makeBook = (): Snapshot => ({
  id: "trip", title: "Trip", date: 1735000000, dayZone: "Asia/Tokyo", revision: 7, owner: "owner",
  members: [{ uid: "owner", name: "Aya" }, { uid: "guest", name: "Aki" }],
  photos: [
    { id: "p1", uid: "guest", minute: 63 },
    { id: "p2", uid: "owner", minute: 66 },
    { id: "p3", uid: "guest", minute: 65, dayOffset: 1 },
    { id: "p4", uid: "owner", minute: 67, dayOffset: 1 },
    { id: "p5", uid: "owner", minute: 68, dayOffset: 1 },
  ],
  scenes: [
    { hour: 1, title: "", notes: [{ id: "n1", uid: "guest", body: "Remove" }], stickers: [], photoOrder: ["p2", "p1"] },
    { hour: 1, dayOffset: 1, title: "Keep", notes: [
      { id: "n2", uid: "guest", body: "Remove too" }, { id: "n3", uid: "owner", body: "Keep me" },
    ], stickers: [{ id: "s", kind: "heart", x: 0.5, y: 0.2 }], photoOrder: ["p5", "p3", "p4"], pagePlaces: { 0: "Station" } },
  ],
});

describe("DiaryRoll account deletion", () => {
  it("acknowledges only a completed deletion for an expired exact token without changing server state", async () => {
    const set = vi.fn();
    const receipt = { get: (field: string) => field === "expiresAt" && completed, ref: { set } };
    let completed = true;
    auth.verifyIdToken.mockRejectedValue(Object.assign(new Error(), { code: "auth/id-token-expired" }));
    lookup.mockImplementation((field, op, digest) => ({
      limit: () => ({ get: async () => ({
        docs: field === "receipt" && op === "==" && digest === hash("original") ? [receipt] : [],
      }) }),
    }));
    const post = async (token: string) => {
      const request = { method: "POST", is: () => true, rawBody: Buffer.alloc(0),
        get: () => "Bearer " + token, body: { action: "deleteAccount" } };
      const response = { set: vi.fn(), status: vi.fn().mockReturnThis(), json: vi.fn() };
      await deleteDiaryAccount(...[request, response] as unknown as Parameters<typeof deleteDiaryAccount>);
      return response.json.mock.calls[0][0];
    };
    expect(await post("original")).toEqual({ deleted: true });
    expect(await post("other")).toEqual({ error: "unauthenticated" });
    completed = false;
    expect(await post("original")).toEqual({ error: "unauthenticated" });
    expect(set).not.toHaveBeenCalled();
    expect(auth.deleteUser).not.toHaveBeenCalled();
  });

  it("takes no account or book IDs from the client", () => {
    const request = { action: "deleteAccount" };
    expect(() => validateDeletionRequest(request)).not.toThrow();
    for (const body of [null, undefined, "deleteAccount", [], {}, { action: "logout" }, { ...request, uid: "someone" },
      { ...request, id: "book" }, { ...request, token: "other" }]) {
      expect(() => validateDeletionRequest(body)).toThrow("invalid");
    }
  });

  it("uses a current guest identity or a recent Apple authentication, never stale guest claims after linking", () => {
    const now = 20000;
    expect(() => requireDeletionAuth("anonymous", 1, false, now)).not.toThrow();
    expect(() => requireDeletionAuth("apple.com", now - 300, true, now)).not.toThrow();
    expect(() => requireDeletionAuth("anonymous", now, true, now)).toThrow("recent-login-required");
    expect(() => requireDeletionAuth("password", now, true, now)).toThrow("recent-login-required");
    for (const time of [now - 301, now + 301, Number.NaN, 0]) {
      expect(() => requireDeletionAuth("apple.com", time, true, now)).toThrow("recent-login-required");
    }
  });

  it("leaves the other authors, collaborative decorations and per-day layouts intact", () => {
    const book = makeBook();
    expect(withdrawMember(book, "guest")).toEqual(["p1", "p3"]);
    expect(book.photos.map(p => p.id)).toEqual(["p2", "p4", "p5"]);
    expect(book.members).toEqual([{ uid: "owner", name: "Aya" }]);
    expect(book.scenes).toEqual([{
      hour: 1, dayOffset: 1, title: "Keep", notes: [{ id: "n3", uid: "owner", body: "Keep me" }],
      stickers: [{ id: "s", kind: "heart", x: 0.5, y: 0.2 }], photoOrder: ["p5", "p4"], pagePlaces: { 0: "Station" },
    }]);
    expect(book.revision).toBe(8);
    expect(JSON.stringify(book)).not.toContain("guest");
  });

  it("keeps the membership discoverable while a multi-batch removal is unfinished", () => {
    const book = makeBook();
    for (let i = 0; i < 8; i++) book.photos.push({ id: "more" + i, uid: "guest", minute: 42 });
    expect(withdrawMember(book, "guest")).toHaveLength(8);
    expect(book.members).toHaveLength(2);
    expect(withdrawMember(book, "guest")).toHaveLength(2);
    expect(book.members).toHaveLength(1);
    expect(book.revision).toBe(9);
  });

  it("cannot remove an owner or an outsider as a peer", () => {
    const book = makeBook();
    for (const uid of ["owner", "stranger"]) expect(() => withdrawMember(book, uid)).toThrow("forbidden");
    expect(book).toEqual(makeBook());
  });
});
