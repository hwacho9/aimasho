import XCTest
@testable import Aimasho

final class InviteTests: XCTestCase {
    @MainActor
    func testReopeningValidatesAndReusesEachRecipientTicket() async throws {
        let cache = PendingInvites()
        let key = PendingInvites.Key(id: UUID(), owner: "owner")
        var issued = 0
        var checked: [String] = []
        var used: Set<String> = []
        let expiresAt = Int(Date().timeIntervalSince1970) + 1_000
        func issue() async throws -> DiaryInvite {
            issued += 1
            return DiaryInvite(token: String(repeating: String(issued), count: 43), expiresAt: expiresAt)
        }
        func preview(_ token: String) async throws -> DiaryPreview {
            checked.append(token)
            return DiaryPreview(id: key.id, title: "Lunch", memberCount: 2, joined: true,
                                redeemed: used.contains(token), expiresAt: expiresAt)
        }

        let first = try await cache.load(key: key, recipients: [41, 42], preview: preview, issue: issue)
        let reopened = try await cache.load(key: key, recipients: [], preview: preview, issue: issue)
        XCTAssertEqual(first.current, reopened.current)
        XCTAssertEqual(reopened.recipients, [41, 42])
        XCTAssertEqual(checked, [try XCTUnwrap(first.current?.token)])
        XCTAssertEqual(issued, 1)

        let next = try await cache.load(key: key, recipients: [], slot: reopened.next, preview: preview, issue: issue)
        XCTAssertNotEqual(first.current, next.current)
        XCTAssertEqual(next.tickets.count, 2)
        used.insert(try XCTUnwrap(next.current?.token))
        let renewed = try await cache.load(key: key, recipients: [], preview: preview, issue: issue)
        XCTAssertNotEqual(renewed.current, next.current)
        XCTAssertNil(renewed.tickets[next.selected])
        XCTAssertEqual(renewed.tickets[first.selected], first.current)
        XCTAssertEqual(issued, 3)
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
        _ = try await cache.load(key: key, recipients: [], preview: unavailable, issue: issue)
        do {
            _ = try await cache.load(key: key, recipients: [], preview: unavailable, issue: issue)
            XCTFail("Do not return an unchecked ticket")
        } catch DiaryServiceError.unavailable {}
        XCTAssertEqual(issued, 1)
        _ = try await cache.load(key: other, recipients: [], preview: unavailable, issue: issue)
        XCTAssertEqual(issued, 2)
    }
}
