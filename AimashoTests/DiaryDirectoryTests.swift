import XCTest
@testable import Aimasho

private actor DirectoryHTTP: DiaryHTTP {
    private var replies: [(Int, String)]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [(Int, String)]) { self.replies = replies }

    func send(_ request: URLRequest) throws -> (Data, Int) {
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.badServerResponse) }
        let (status, text) = replies.removeFirst()
        return (Data(text.utf8), status)
    }
}

final class DiaryDirectoryTests: XCTestCase {
    @MainActor
    func testAvatarChoicesStayWithTheirOwner() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let disk = DiaryDisk(url: url)
        let guest = DiaryStore(disk: disk, service: nil)
        let initial = guest.avatars[0]
        defer { guest.chooseAvatar(initial, uid: nil) }
        let sun = DiaryAvatar(preset: "sticker-sun")
        guest.chooseAvatar(sun, uid: nil)
        let store = DiaryStore(disk: disk, service: nil)
        XCTAssertEqual(store.avatars[0], sun)
        let account = AppleAccount(uid: UUID().uuidString, user: "a", needsLogin: false)
        store.appleAccount = account
        XCTAssertNil(store.avatars[0])
        store.chooseAvatar(sun, uid: nil)
        store.chooseAvatar(DiaryAvatar(preset: "../sun"), uid: account.uid)
        XCTAssertNil(store.avatars[0])
        store.chooseAvatar(sun, uid: account.uid)
        XCTAssertEqual(store.avatars[0], sun)
        store.appleAccount = AppleAccount(uid: account.uid, user: "a", needsLogin: true)
        XCTAssertNil(store.avatars[0])
        store.appleAccount = account
        XCTAssertEqual(store.avatars[0], sun)
        store.chooseAvatar(nil, uid: account.uid)
        XCTAssertNil(store.avatars[0])
        store.appleAccount = nil
        XCTAssertEqual(store.avatars[0], sun)
        DiaryProfile.clearAvatar(uid: account.uid)
    }

    @MainActor
    func testAvatarFollowsFriendUIDAcrossSharedBooksAndResets() async throws {
        #if DEBUG
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = DiaryStore(disk: DiaryDisk(url: root.appendingPathComponent("first.json")),
                               service: FirebaseDiaryService.forTestingEmulator())
        let peer = DiaryStore(disk: DiaryDisk(url: root.appendingPathComponent("peer.json")),
                              service: FirebaseDiaryService.forTestingEmulator())
        let id = try await owner.createShared(title: "Walk", date: .now, name: "Same")
        let invite = try await owner.inviteShared(id: id)
        _ = try await peer.joinShared(token: invite.token, name: "Same")
        try await owner.syncOnce(id: id)
        let uid = try XCTUnwrap(owner.avatarOwnerID)
        let other = try XCTUnwrap(peer.avatarOwnerID)
        defer { DiaryProfile.clearAvatar(uid: uid); DiaryProfile.clearAvatar(uid: other) }
        let friend = try XCTUnwrap(peer.book(id)?.sharing?.people[uid])
        let second = try await owner.createShared(title: "Coffee", date: .now, name: "Same")
        let secondInvite = try await owner.inviteShared(id: second)
        _ = try await peer.joinShared(token: secondInvite.token, name: "Same")
        XCTAssertEqual(peer.book(second)?.sharing?.people[uid], friend)
        let avatar = DiaryAvatar(preset: "sticker-heart")
        owner.chooseAvatar(avatar, uid: uid)
        await owner.refreshAvatars(focus: id)
        XCTAssertFalse(owner.avatarPending)
        await peer.refreshAvatars(focus: second)
        XCTAssertEqual(peer.avatars[friend], avatar)
        XCTAssertNotEqual(peer.avatars[0], avatar)
        owner.chooseAvatar(nil, uid: uid)
        await owner.refreshAvatars(focus: id)
        await peer.refreshAvatars(focus: id)
        XCTAssertNil(peer.avatars[friend])
        #endif
    }

    func testProfileRequiresOneToTwelveVisibleCharacters() {
        XCTAssertNil(DiaryProfile.validName(" \n  "))
        XCTAssertNil(DiaryProfile.validName(" \u{200b}"))
        XCTAssertNil(DiaryProfile.validName("a\nb"))
        XCTAssertNil(DiaryProfile.validName("1234567890123"))
        XCTAssertEqual(DiaryProfile.validName("　はる  "), "はる")
        XCTAssertEqual(DiaryProfile.validName("👩🏾‍💻12345678901"), "👩🏾‍💻12345678901")
    }

    func testProfileCacheIsIsolatedPerAccountAndClearedOnLogout() {
        let first = UUID().uuidString, second = UUID().uuidString
        DiaryProfile.cache("하루", uid: first)
        XCTAssertNil(DiaryProfile.cachedName(uid: second))
        DiaryProfile.cache("はる", uid: second)
        XCTAssertEqual(DiaryProfile.cachedName(uid: first), "하루")
        DiaryProfile.cache(nil, uid: first)
        XCTAssertNil(DiaryProfile.cachedName(uid: first))
        XCTAssertEqual(DiaryProfile.cachedName(uid: second), "はる")
        DiaryProfile.cache(nil, uid: second)
    }

    private let documentName = "projects/aimasho/databases/(default)/documents/users/u_1"
    private let identity = DiaryIdentity(uid: "u_1", token: "test.identity.token", expires: .distantFuture)
    private let committed = (200, #"{"writeResults":[{"transformResults":[{"nullValue":null}]}]}"#)

    private func document(_ ids: [UUID]) -> String {
        let values = ids.map { #"{"stringValue":"\#($0.uuidString)"}"# }.joined(separator: ",")
        return #"{"name":"\#(documentName)","fields":{"diaryBookIDs":{"arrayValue":{"values":[\#(values)]}}}}"#
    }

    func testAtomicAppendPreservesProfileAndReturnsIDsFromBothDevices() async throws {
        let first = UUID(), second = UUID(), remote = UUID()
        let http = DirectoryHTTP([committed, (200, document([first, second, remote, remote]))])
        let result = try await DiaryDirectory(http: http).merge(ids: [first, second], as: identity)
        XCTAssertEqual(result, [first, second, remote])

        let requests = await http.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["POST", "GET"])
        guard requests.count == 2 else { return }
        let root = "https://firestore.googleapis.com/v1/"
        XCTAssertEqual(requests[0].url?.absoluteString, root + "projects/aimasho/databases/(default)/documents:commit")
        XCTAssertEqual(requests[1].url?.absoluteString, root + documentName + "?mask.fieldPaths=diaryBookIDs")
        XCTAssertNil(requests[1].httpBody)
        for request in requests {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test.identity.token")
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        }

        let data = try XCTUnwrap(requests[0].httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let writes = try XCTUnwrap(body["writes"] as? [[String: Any]])
        XCTAssertEqual(writes.count, 1)
        let write = try XCTUnwrap(writes.first)
        XCTAssertEqual(Set(write.keys), ["update", "updateMask", "updateTransforms"])
        XCTAssertEqual(write["update"] as? [String: String], ["name": documentName])
        XCTAssertEqual(write["updateMask"] as? [String: [String]], ["fieldPaths": []])
        let transforms = try XCTUnwrap(write["updateTransforms"] as? [[String: Any]])
        XCTAssertEqual(transforms.count, 1)
        let transform = try XCTUnwrap(transforms.first)
        XCTAssertEqual(transform["fieldPath"] as? String, "diaryBookIDs")
        let union = try XCTUnwrap(transform["appendMissingElements"] as? [String: [[String: String]]])
        let expected = [first.uuidString, second.uuidString].sorted().map { ["stringValue": $0] }
        XCTAssertEqual(union, ["values": expected])
    }

    func testRestoreDoesNotWriteToEmptyProfile() async throws {
        let remote = UUID()
        let http = DirectoryHTTP([
            (404, "{}"), (200, #"{"name":"\#(documentName)"}"#),
            (200, #"{"name":"\#(documentName)","fields":{"diaryBookIDs":{"arrayValue":{}}}}"#),
            (200, document([remote]))
        ])
        let directory = DiaryDirectory(http: http)
        for _ in 0..<3 {
            let ids = try await directory.merge(ids: [], as: identity)
            XCTAssertTrue(ids.isEmpty)
        }
        let ids = try await directory.merge(ids: [], as: identity)
        XCTAssertEqual(ids, [remote])
        let requests = await http.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["GET", "GET", "GET", "GET"])
    }

    func testMalformedRepliesAndFailedCommitsCannotClaimSuccess() async throws {
        let badUUID = document([UUID()]).replacingOccurrences(of: "stringValue", with: "integerValue")
        let id = UUID()
        for reply in ["{}", "invalid", #"{"name":"other"}"#, badUUID,
                      document([id]).replacingOccurrences(of: id.uuidString, with: "not-an-id")] {
            await expect(.invalidResponse, replies: [(200, reply)])
        }
        let errors: [(Int, DiaryServiceError)] = [
            (401, .authentication), (403, .forbidden), (429, .limit), (503, .unavailable), (200, .invalidResponse)
        ]
        for (status, error) in errors {
            await expect(error, replies: [(status, "{}")], ids: [id])
        }
        await expect(.invalidResponse, replies: [committed, (200, document([]))], ids: [id])
        await expect(.invalidResponse, replies: [committed, (404, "{}")], ids: [id])
    }

    func testRejectsUnsafeIdentityAndExcessiveRequests() async {
        for uid in ["", "../other", "x/y", "u?mask.fieldPaths=name", "u%2Fy", String(repeating: "x", count: 129)] {
            let bad = DiaryIdentity(uid: uid, token: identity.token, expires: .distantFuture)
            await expect(.authentication, replies: [], user: bad)
        }
        let expired = DiaryIdentity(uid: identity.uid, token: identity.token, expires: .distantPast)
        await expect(.authentication, replies: [], user: expired)
        let many = (0...1_024).map { _ in UUID() }
        await expect(.limit, replies: [], ids: Set(many))
        await expect(.limit, replies: [(200, document(many))])
    }

    private func expect(_ expected: DiaryServiceError, replies: [(Int, String)],
                        ids: Set<UUID> = [], user: DiaryIdentity? = nil) async {
        let http = DirectoryHTTP(replies)
        do {
            _ = try await DiaryDirectory(http: http).merge(ids: ids, as: user ?? identity)
            XCTFail("Expected failure")
        } catch {
            XCTAssertEqual(error as? DiaryServiceError, expected)
        }
        let count = await http.requests.count
        XCTAssertEqual(count, replies.count)
    }
}
