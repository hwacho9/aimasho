import { Timestamp } from "firebase-admin/firestore";
import { describe, expect, it } from "vitest";
import { activeInvitations, invitationRecord } from "./invitations.js";

describe("direct invitation expiry", () => {
  const first = Timestamp.fromMillis(10_000);
  const last = Timestamp.fromMillis(12_000);
  const original = { recipients: ["first", "second"], expiresAt: first };

  it("reads old requests without migrating them and releases all seats at the deadline", () => {
    expect(activeInvitations(undefined, 1).size).toBe(0);
    expect(invitationRecord(activeInvitations(original, 9_999))).toEqual(original);
    expect(activeInvitations(original, 10_000).size).toBe(0);
  });

  it("keeps each batch's deadline as friends join, decline, or time out", () => {
    const waiting = activeInvitations(original, 8_000);
    waiting.set("third", last);
    const combined = invitationRecord(waiting);
    expect(combined.expiresAt).toEqual(last);
    expect(activeInvitations(combined, 9_000)).toEqual(waiting);
    expect(activeInvitations(combined, 10_000)).toEqual(new Map([["third", last]]));
    expect(activeInvitations(combined, 12_000).size).toBe(0);
    waiting.delete("first");
    expect(activeInvitations(invitationRecord(waiting), 9_000)).toEqual(waiting);
    waiting.delete("third");
    expect(invitationRecord(waiting)).toEqual({ recipients: ["second"], expiresAt: first });
  });
});
