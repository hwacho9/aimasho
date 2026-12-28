import XCTest
@testable import Aimasho

private struct ModerationCredentials: DiaryCredentials {
    func load() -> String? { "saved" }
    func save(_ token: String) {}
    func remove() {}
}

private actor ModerationHTTP: DiaryHTTP {
    let uid = UUID().uuidString
    private var replies: [(Int, String)]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [(Int, String)]) { self.replies = replies }

    func send(_ request: URLRequest) throws -> (Data, Int) {
        if request.url?.path == "/v1/token" {
            let response = #"{"id_token":"jwt","user_id":"\#(uid)","refresh_token":"saved","expires_in":"3600"}"#
            return (Data(response.utf8), 200)
        }
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.badServerResponse) }
        let (status, body) = replies.removeFirst()
        return (Data(body.utf8), status)
    }

    nonisolated func client() throws -> FirebaseDiaryService {
        let backend = try XCTUnwrap(DiaryBackend.production(apiKey: "test-only-api-key"))
        return FirebaseDiaryService(backend: backend, credentials: ModerationCredentials(), http: self)
    }
}

final class DiaryModerationTests: XCTestCase {
    private let blocked = #"{"blocked":[{"uid":"peer","name":"Ren"}]}"#
    private let empty = #"{"blocked":[]}"#

    private func snapshot(_ uid: String, member: String = "peer") -> SharedSnapshot {
        SharedSnapshot(id: UUID(), title: "Picnic", date: Int(Date().timeIntervalSince1970),
                       dayZone: "Asia/Tokyo", owner: uid, revision: 2,
                       members: [SharedMember(uid: uid, name: "Me"), SharedMember(uid: member, name: "Ren")],
                       photos: [], scenes: [])
    }

    func testReportContainsOnlySelectedFieldsAndUsesAuthenticatedUID() async throws {
        let http = ModerationHTTP([(200, #"{"reported":true}"#)])
        let client = try http.client()
        let id = UUID()
        try await client.reportUser(id: id, targetUID: "peer", uid: http.uid, reason: .privacy, details: "  s1  ")
        for (target, description) in [(http.uid, ""), ("peer", String(repeating: "가", count: 501)),
                                      ("peer", "x" + String(repeating: "\u{0300}", count: 4096))] {
            do {
                try await client.reportUser(id: id, targetUID: target, uid: http.uid, reason: .spam, details: description)
                XCTFail("Invalid report was sent")
            } catch DiaryServiceError.invalidRequest {}
        }
        let requests = await http.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body, ["action": "reportUser", "id": id.uuidString, "targetUID": "peer",
                              "reason": "privacy", "details": "s1"])
    }

    @MainActor
    func testGuestBlockHidesAllCommonDiariesAndPreservesPendingEditsAcrossRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = DiaryDisk(url: root.appendingPathComponent("diary.json"))
        let http = ModerationHTTP([(200, blocked), (200, empty)])
        let client = try http.client()
        let uid = http.uid
        let store = DiaryStore(disk: disk, service: client)
        defer { store.clearBlockCache(uid: uid) }
        let first = snapshot(uid), second = snapshot(uid), unrelated = snapshot(uid, member: "other")
        try await store.apply(first, as: uid, joining: true)
        try await store.apply(unrelated, as: uid, joining: true)
        try await store.apply(second, as: uid, joining: true)
        XCTAssertTrue(store.update { $0.edit(11) { $0.notes = [DiaryNote(person: 0, body: "Pending")] } })
        let prior = try XCTUnwrap(store.book(second.id))
        XCTAssertTrue(prior.hasPendingEdits)
        do {
            try await store.changeBlock(targetUID: "other", uid: uid, in: first.id)
            XCTFail("Must verify membership in this diary")
        } catch DiaryServiceError.forbidden {}
        try await store.changeBlock(targetUID: "peer", uid: uid, in: first.id)
        XCTAssertEqual(store.visibleArchive.books.map(\.id), [unrelated.id])
        XCTAssertNil(store.book(second.id))
        XCTAssertFalse(store.update { $0.title = "Should not change" })
        do {
            try await store.apply(second, as: uid, joining: true)
            XCTFail("A late sync response must not restore a hidden diary")
        } catch DiaryServiceError.blocked {}
        let restored = DiaryStore(disk: disk, service: client)
        XCTAssertEqual(restored.visibleArchive.books.map(\.id), [unrelated.id])
        XCTAssertEqual(restored.archive.books.first { $0.id == second.id }, prior)
        try await restored.changeBlock(targetUID: "peer", uid: uid, in: nil)
        XCTAssertEqual(restored.visibleArchive.books.count, 3)
        XCTAssertEqual(restored.book(second.id), prior)
        let requests = await http.requests
        let bodies = try requests.map { try JSONDecoder().decode([String: String].self, from: XCTUnwrap($0.httpBody)) }
        XCTAssertEqual(bodies, [["action": "blockUser", "id": first.id.uuidString, "targetUID": "peer"],
                                ["action": "unblockUser", "targetUID": "peer"]])
    }

    @MainActor
    func testRemoteBlockHidesStaleMembershipAndBadListCannotResetIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let http = ModerationHTTP([(410, #"{"error":"blocked"}"#), (200, blocked),
                                   (200, #"{"blocked":[{"uid":"","name":"Ren"}]}"#), (200, empty)])
        let store = DiaryStore(disk: DiaryDisk(url: root.appendingPathComponent("diary.json")), service: try http.client())
        defer { store.clearBlockCache(uid: http.uid) }
        try await store.refreshBlockedUsers()
        let initialRequests = await http.requests
        XCTAssertTrue(initialRequests.isEmpty)
        let stale = snapshot(http.uid, member: "old")
        try await store.apply(stale, as: http.uid, joining: true)
        try await store.syncOnce(id: stale.id)
        XCTAssertNil(store.book(stale.id))
        XCTAssertEqual(store.blockedUsers.map(\.uid), ["peer"])
        do {
            try await store.refreshBlockedUsers()
            XCTFail("Unexpected invalid user")
        } catch DiaryServiceError.invalidResponse {}
        XCTAssertNil(store.book(stale.id))
        try await store.refreshBlockedUsers()
        XCTAssertNotNil(store.book(stale.id))
    }
}
