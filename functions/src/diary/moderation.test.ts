import { describe, expect, it } from "vitest";
import { hash } from "./domain.js";
import { hidden, moderationCommand } from "./moderation.js";

const id = "1AA504EC-348D-46A6-8705-845D3A739421";
const block = { action: "blockUser", id, targetUID: "member" };
const report = { ...block, action: "reportUser", reason: "privacy" };

describe("shared diary moderation", () => {
  it("accepts only the authorized protocol and never takes the reporting UID from the request", () => {
    for (const input of [{ action: "blockedUsers" }, { action: "unblockUser", targetUID: "member" }, block, report]) {
      expect(moderationCommand(input)).toEqual(input);
      expect(() => moderationCommand({ ...input, uid: "spoof" })).toThrow("invalid");
    }
    expect(moderationCommand({ action: "read", id })).toBeUndefined();
    for (const input of [
      { ...report, targetUID: "" }, { ...block, targetUID: " " }, { ...report, targetUID: "a".repeat(129) },
      { ...report, id: "BAD" }, { ...report, details: null }, { ...report, reason: "anything" },
      { ...report, reason: 0 }, { ...block, action: "unblockUser" }, { action: "blockUser", targetUID: "member" },
      { ...report, reporterUID: "forged" }, { ...report, status: "accepted" },
    ]) expect(() => moderationCommand(input)).toThrow("invalid");
  });

  it("bounds details in user-perceived characters and bytes", () => {
    expect(moderationCommand({ ...report, details: "   " })).toEqual(report);
    for (const reason of ["harassment", "inappropriate", "privacy", "spam", "other"]) {
      const details = "🇯🇵".repeat(500);
      expect(moderationCommand({ ...report, reason, details })).toEqual({ ...report, reason, details });
    }
    for (const details of ["가".repeat(501), "A" + "\u0300".repeat(4096)]) {
      expect(() => moderationCommand({ ...report, details })).toThrow("invalid");
    }
  });

  it("hides a diary by the member's UID across display names, not by namesakes", () => {
    const targets = new Set([hash("member")]);
    expect(hidden({ members: [{ uid: "another", name: "Alex" }] }, targets)).toBe(false);
    expect(hidden({ members: [{ uid: "another", name: "Alex" }, { uid: "member", name: "Changed" }] }, targets)).toBe(true);
  });
});
