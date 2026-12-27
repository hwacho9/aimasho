import XCTest
@testable import Aimasho

final class InviteTests: XCTestCase {
    @MainActor
    func testOneLinkRemainsReusableAcrossMultipleMembersUntilExpired() async throws {
        let cache = PendingInvites()
        let key = PendingInvites.Key(id: UUID(), owner: "owner")
        var issued = 0
        var checked: [String] = []
        var count = 1
        var expired = false
        let expiresAt = Int(Date().timeIntervalSince1970) + 1_000
        func issue() async throws -> DiaryInvite {
            issued += 1
            return DiaryInvite(token: String(repeating: String(issued), count: 43), expiresAt: expiresAt)
        }
        func preview(_ token: String) async throws -> DiaryPreview {
            checked.append(token)
            return DiaryPreview(id: key.id, title: "Lunch", memberCount: count, joined: true,
                                redeemed: false, expiresAt: expired ? 0 : expiresAt)
        }

        let first = try await cache.load(key: key, preview: preview, issue: issue)
        for participants in 2...7 {
            count = participants
            let reopened = try await cache.load(key: key, preview: preview, issue: issue)
            XCTAssertEqual(first, reopened)
            XCTAssertEqual(issued, 1)
        }
        XCTAssertEqual(checked, Array(repeating: first.token, count: 6))
        count = 8
        do {
            _ = try await cache.load(key: key, preview: preview, issue: issue)
            XCTFail("No invitation after the diary fills up")
        } catch DiaryServiceError.limit {}
        XCTAssertEqual(issued, 1)
        count = 5
        expired = true
        let renewed = try await cache.load(key: key, preview: preview, issue: issue)
        XCTAssertNotEqual(renewed, first)
        XCTAssertEqual(issued, 2)
    }

    @MainActor
    func testOfflineCheckDoesNotIssueAnotherTicketAndOwnersAreIsolated() async throws {
        let cache = PendingInvites()
        let key = PendingInvites.Key(id: UUID(), owner: "A")
        let other = PendingInvites.Key(id: key.id, owner: "B")
        var issued = 0
        func issue() async throws -> DiaryInvite {
            issued += 1
            return DiaryInvite(token: String(repeating: "L", count: 43), expiresAt: Int(Date().timeIntervalSince1970) + 100)
        }
        func unavailable(_ token: String) async throws -> DiaryPreview { throw DiaryServiceError.unavailable }
        _ = try await cache.load(key: key, preview: unavailable, issue: issue)
        do {
            _ = try await cache.load(key: key, preview: unavailable, issue: issue)
            XCTFail("Do not return an unchecked ticket")
        } catch DiaryServiceError.unavailable {}
        XCTAssertEqual(issued, 1)
        _ = try await cache.load(key: other, preview: unavailable, issue: issue)
        XCTAssertEqual(issued, 2)
    }
}
