import XCTest
@testable import Aimasho

private actor TestCredentials: DiaryCredentials {
    private var token: String?
    private let locked: Bool

    init(_ token: String? = nil, locked: Bool = false) {
        self.token = token
        self.locked = locked
    }

    func load() throws -> String? {
        if locked { throw DiaryServiceError.authentication }
        return token
    }

    func save(_ token: String) { self.token = token }
    func remove() { token = nil }
}

private actor ScriptedDiaryHTTP: DiaryHTTP {
    private var responses: [(Int, String)]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [(Int, String)]) { self.responses = responses }

    func send(_ request: URLRequest) throws -> (Data, Int) {
        requests.append(request)
        guard !responses.isEmpty else { throw URLError(.badServerResponse) }
        let (status, json) = responses.removeFirst()
        return (Data(json.utf8), status)
    }
}

final class DiaryServiceTests: XCTestCase {
    private let backend = DiaryBackend.production(apiKey: "test-only-api-key")!
    private let signup = (200, #"{"idToken":"first","localId":"u1","refreshToken":"a+b/=&","expiresIn":"3600"}"#)
    private let refresh = (200, #"{"id_token":"second","user_id":"u1","refresh_token":"rotated","expires_in":"3600"}"#)
    private let invite = (200, #"{"token":"one-use","expiresAt":1770000000}"#)
    private let proof = AppleProof(user: "apple-user", identityToken: "id+token&part=/token", nonce: "raw+nonce&value=123")

    private func appleReply(uid: String = "u1") -> (Int, String) {
        (200, #"{"providerId":"apple.com","localId":"\#(uid)","idToken":"apple-id","refreshToken":"apple-refresh","expiresIn":"3600"}"#)
    }

    private func verifyAppleRequest(_ request: URLRequest, linking token: String? = nil, recovery: Bool = false) throws {
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString,
                       "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=test-only-api-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"), Bundle.main.bundleIdentifier)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["requestUri"] as? String, "http://localhost")
        XCTAssertEqual(body["returnSecureToken"] as? Bool, true)
        XCTAssertEqual(body["idToken"] as? String, token)
        if recovery { XCTAssertEqual(body["autoCreate"] as? Bool, false) }
        let form = try XCTUnwrap(body["postBody"] as? String)
        XCTAssertFalse(form.contains("+"), "A literal plus would be parsed as a space")
        let items = try XCTUnwrap(URLComponents(string: "https://example.test/?\(form)")?.queryItems)
        XCTAssertEqual(items.map(\.name).sorted(), ["id_token", "nonce", "providerId"])
        XCTAssertEqual(items.first { $0.name == "providerId" }?.value, "apple.com")
        XCTAssertEqual(items.first { $0.name == "nonce" }?.value, proof.nonce)
        XCTAssertEqual(items.first { $0.name == "id_token" }?.value, proof.identityToken)
    }

    func testAppleLinkPreservesGuestUIDAndUsesLinkedSession() async throws {
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([signup, appleReply(), invite])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let guest = try await service.userID()
        let linked = try await service.authenticateApple(proof, mode: .link(uid: guest))
        XCTAssertEqual(linked, guest)
        _ = try await service.invite(id: UUID())
        let requests = await http.requests
        XCTAssertEqual(requests.count, 3)
        try verifyAppleRequest(XCTUnwrap(requests.dropFirst().first), linking: "first")
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer apple-id")
    }

    func testAppleSignInRestoresAfterTokenRotationWithoutCreatingGuest() async throws {
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([appleReply(), refresh])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let uid = try await service.authenticateApple(proof, mode: .signIn)
        XCTAssertEqual(uid, "u1")
        let restored = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let restoredUID = try await restored.userID()
        XCTAssertEqual(restoredUID, uid)
        let restarted = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let account = try await restarted.appleAccount()
        XCTAssertEqual(account?.uid, uid)
        XCTAssertEqual(account?.user, proof.user)
        XCTAssertEqual(account?.needsLogin, false)
        let requests = await http.requests
        XCTAssertEqual(requests.count, 2)
        try verifyAppleRequest(XCTUnwrap(requests.first))
        XCTAssertEqual(requests.last?.url?.host, "securetoken.googleapis.com")
        let body = try XCTUnwrap(requests.last?.httpBody)
        XCTAssertEqual(String(decoding: body, as: UTF8.self).removingPercentEncoding,
                       "grant_type=refresh_token&refresh_token=apple-refresh")
    }

    func testStoredAppleUIDCannotChangeDuringRefreshAfterRestart() async throws {
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([appleReply(uid: "original"), refresh])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        _ = try await service.authenticateApple(proof, mode: .signIn)
        let saved = try await credentials.load()
        let restored = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        do {
            _ = try await restored.userID()
            XCTFail("A refresh must not change the UID of the saved account")
        } catch DiaryServiceError.authentication {}
        let after = try await credentials.load()
        XCTAssertEqual(after, saved)
    }

    func testConflictsAndRejectedAppleLinksKeepGuestCredentials() async throws {
        let failures = [
            appleReply(uid: "wrong"),
            (400, #"{"error":{"message":"FEDERATED_USER_ID_ALREADY_LINKED"}}"#),
            (200, #"{"needConfirmation":true,"providerId":"apple.com","localId":"u1","idToken":"invalid","refreshToken":"invalid","expiresIn":"3600"}"#),
            (503, "{}")
        ]
        for failure in failures {
            let credentials = TestCredentials()
            let http = ScriptedDiaryHTTP([signup, failure, invite])
            let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
            let guest = try await service.userID()
            do {
                _ = try await service.authenticateApple(proof, mode: .link(uid: guest))
                XCTFail("Link must not replace the guest or accept an unconfirmed identity")
            } catch AppleLoginError.conflict {
                XCTAssertNotEqual(failure.0, 503)
            } catch DiaryServiceError.unavailable {
                XCTAssertEqual(failure.0, 503)
            }
            let saved = try await credentials.load()
            let account = try await service.appleAccount()
            XCTAssertEqual(saved, "a+b/=&")
            XCTAssertNil(account)
            _ = try await service.invite(id: UUID())
            let requests = await http.requests
            XCTAssertEqual(requests.count, 3)
            XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer first")
        }
    }

    func testRevokedAppleSessionRequiresRecoveryWithSameUID() async throws {
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([appleReply(), appleReply(uid: "wrong"), appleReply()])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let uid = try await service.authenticateApple(proof, mode: .signIn)
        try await service.invalidateApple(user: proof.user)
        let restored = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        do {
            _ = try await restored.userID()
            XCTFail("A revoked account must not refresh or fall back to anonymous sign-up")
        } catch DiaryServiceError.authentication {}
        do {
            _ = try await restored.authenticateApple(proof, mode: .recover(uid: uid))
            XCTFail("Recovery must reject a different UID")
        } catch AppleLoginError.conflict {}
        let pending = try await restored.appleAccount()
        XCTAssertEqual(pending?.uid, uid)
        XCTAssertEqual(pending?.needsLogin, true)
        let recovered = try await restored.authenticateApple(proof, mode: .recover(uid: uid))
        XCTAssertEqual(recovered, uid)
        let account = try await restored.appleAccount()
        XCTAssertEqual(account?.needsLogin, false)
        let requests = await http.requests
        XCTAssertEqual(requests.count, 3)
        try verifyAppleRequest(XCTUnwrap(requests.last), recovery: true)
    }

    func testAppleSignOutClearsStoredAndCachedSession() async throws {
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([appleReply(uid: "apple-uid"), signup])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let uid = try await service.authenticateApple(proof, mode: .signIn)
        try await service.signOutApple(uid: uid)
        let saved = try await credentials.load()
        let account = try await service.appleAccount()
        XCTAssertNil(saved)
        XCTAssertNil(account)
        let guest = try await service.userID()
        XCTAssertEqual(guest, "u1")
        XCTAssertNotEqual(guest, uid)
    }

    func testConfigurationRequiresValidKeyAndHasFixedOrigin() {
        for key in ["", "$(AIMASHO_FIREBASE_API_KEY)", "test-only-api-key&project=another"] {
            XCTAssertNil(DiaryBackend.production(apiKey: key))
        }
        XCTAssertEqual(backend.endpoint.absoluteString, "https://asia-northeast1-aimasho.cloudfunctions.net/sharedDiary")
    }

    func testConcurrentRequestsShareOneSignUpAndReuseSavedIdentityAfterRestart() async throws {
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([signup, invite, refresh])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        async let first = service.userID()
        async let second = service.userID()
        async let third = service.invite(id: UUID())
        let values = try await (first, second, third)
        XCTAssertEqual(values.0, "u1")
        XCTAssertEqual(values.1, "u1")
        XCTAssertEqual(values.2, DiaryInvite(token: "one-use", expiresAt: 1770000000))
        let restored = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let uid = try await restored.userID()
        XCTAssertEqual(uid, "u1")
        let token = try await credentials.load()
        XCTAssertEqual(token, "rotated")
        let requests = await http.requests
        XCTAssertEqual(requests.map { $0.url?.host }, ["identitytoolkit.googleapis.com", backend.endpoint.host,
                                                       "securetoken.googleapis.com"])
        let auth = try XCTUnwrap(requests.last)
        XCTAssertEqual(auth.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(auth.httpBody, Data("grant_type=refresh_token&refresh_token=a%2Bb%2F%3D%26".utf8))
    }

    func testUnauthorizedRequestRetriesOnceWithFreshTokenAndIdenticalBody() async throws {
        let http = ScriptedDiaryHTTP([signup, (401, "{}"), refresh, (401, "{}")])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        do {
            _ = try await service.invite(id: UUID())
            XCTFail("Should reject repeated authorization failures")
        } catch let error as DiaryServiceError {
            XCTAssertEqual(error, .authentication)
        }
        let requests = await http.requests.filter { $0.url == backend.endpoint }
        XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer first", "Bearer second"])
        XCTAssertEqual(requests.first?.httpBody, requests.last?.httpBody)
    }

    func testLockedKeychainAndRejectedRefreshNeverCreateNewUsers() async throws {
        for locked in [false, true] {
            let credentials = TestCredentials("saved", locked: locked)
            let http = ScriptedDiaryHTTP([(400, "{}"), signup])
            let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
            do {
                _ = try await service.userID()
                XCTFail("No identity available")
            } catch let error as DiaryServiceError {
                XCTAssertEqual(error, .authentication)
            }
            let requests = await http.requests
            XCTAssertEqual(requests.map { $0.url?.host }, locked ? [] : ["securetoken.googleapis.com"])
            if !locked {
                let token = try await credentials.load()
                XCTAssertEqual(token, "saved")
            }
        }
    }

    func testSnapshotAndImageWireFormat() async throws {
        let id = UUID(), photo = UUID()
        let scene = SharedScene(hour: 12, title: "Lunch", notes: [SharedNote(id: UUID(), uid: "u1", body: "Hi")],
                                stickers: [DiarySticker(kind: "train", x: 0.5, y: 0.5)])
        let book = SharedSnapshot(id: id, title: "Trip", date: 1770000000, dayZone: "Asia/Tokyo", owner: "u1",
                                  revision: 2, members: [SharedMember(uid: "u1", name: "Alex")],
                                  photos: [SharedPhoto(id: photo, minute: 734, uid: "u1")], scenes: [scene])
        let result = (200, String(decoding: try JSONEncoder().encode(book), as: UTF8.self))
        let http = ScriptedDiaryHTTP([signup] + Array(repeating: result, count: 8) + [(200, #"{"jpeg":"AQID"}"#)])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let created = try await service.create(id: id, title: "Trip", date: book.date, dayZone: book.dayZone, name: "Alex")
        XCTAssertEqual(created, book)
        _ = try await service.join(token: "one-use", name: "Alex")
        _ = try await service.read(id: id, revision: nil)
        _ = try await service.read(id: id, revision: 2)
        _ = try await service.add(id: id, photoID: photo, minute: 734, jpeg: Data([1, 2, 3]))
        _ = try await service.retime(id: id, photoID: photo, minute: 759)
        _ = try await service.edit(id: id, revision: 2, scene: scene)
        _ = try await service.remove(id: id, photoID: photo)
        let bytes = try await service.image(id: id, photoID: photo)
        XCTAssertEqual(bytes, Data([1, 2, 3]))
        let requests = await http.requests.filter { $0.url == backend.endpoint }
        let bodies = try requests.map { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer first")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        }
        XCTAssertEqual(bodies.map { $0["action"] as? String },
                       ["create", "join", "read", "read", "add", "retime", "edit", "remove", "image"])
        guard bodies.count == 9 else { return }
        XCTAssertEqual(bodies[0]["date"] as? Int, book.date)
        XCTAssertEqual(Set(bodies[1].keys), ["action", "name", "token"])
        XCTAssertNil(bodies[2]["revision"])
        XCTAssertEqual(bodies[3]["revision"] as? Int, 2)
        XCTAssertEqual(bodies[4]["photoID"] as? String, photo.uuidString)
        XCTAssertEqual(bodies[4]["jpeg"] as? String, "AQID")
        XCTAssertEqual(bodies[5]["minute"] as? Int, 759)
        XCTAssertEqual((bodies[6]["scene"] as? [String: Any])?["hour"] as? Int, 12)
        XCTAssertEqual(bodies[7]["id"] as? String, id.uuidString)
        XCTAssertEqual(Set(bodies[8].keys), ["action", "id", "photoID"])
    }

    func testActionFailuresDoNotRetryOrChangeUsers() async throws {
        let cases: [(Int, DiaryServiceError)] = [
            (400, .invalidRequest), (403, .forbidden), (409, .conflict), (410, .invalidInvite),
            (413, .limit), (429, .limit), (503, .unavailable), (200, .invalidResponse)
        ]
        let http = ScriptedDiaryHTTP([signup] + cases.map { ($0.0, "{}") })
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        for (_, expected) in cases {
            do {
                _ = try await service.join(token: "bad", name: "Alex")
                XCTFail("Expected rejection")
            } catch let error as DiaryServiceError {
                XCTAssertEqual(error, expected)
            }
        }
    }
}

extension DiaryServiceTests {
    private func snapshot(owner: String = "u1") -> SharedSnapshot {
        SharedSnapshot(id: UUID(), title: "Trip", date: 1_770_000_000, dayZone: "Asia/Tokyo",
                       owner: owner, revision: 1, members: [SharedMember(uid: owner, name: "Alex")],
                       photos: [], scenes: [])
    }

    private func cached(_ state: SharedSnapshot) throws -> DiaryBook {
        try DiaryBook.reconciled(state, userID: state.owner, people: [state.owner: 0], sources: [:], local: nil)
    }

    private func directoryReply(_ ids: [UUID]) -> (Int, String) {
        let values = ids.map { #"{"stringValue":"\#($0.uuidString)"}"# }.joined(separator: ",")
        let name = "projects/aimasho/databases/(default)/documents/users/u1"
        return (200, #"{"name":"\#(name)","fields":{"diaryBookIDs":{"arrayValue":{"values":[\#(values)]}}}}"#)
    }

    @MainActor
    func testStoreLinksGuestRestoresSharedBooksAndKeepsActivePrivateDiaryOnSignOut() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let personal = DiaryBook(title: "My private day", date: Date(timeIntervalSince1970: 1_770_000_000), people: [0])
        let existing = snapshot(), remote = snapshot()
        try disk.save(DiaryArchive(books: [personal, try cached(existing)]))
        let commit = (200, #"{"writeResults":[{}]}"#)
        let directory = directoryReply([existing.id, remote.id])
        let read = (200, String(decoding: try JSONEncoder().encode(remote), as: UTF8.self))
        let http = ScriptedDiaryHTTP([refresh, appleReply(), commit, directory, read, commit, directory])
        let credentials = TestCredentials("guest-token")
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let store = DiaryStore(disk: disk, service: service)
        let mode = try store.appleMode(account: nil)
        XCTAssertEqual(mode, .link(uid: existing.owner))
        try await store.connectApple(proof, mode: mode)
        XCTAssertEqual(store.appleAccount?.uid, existing.owner)
        let restored = try await store.restoreAppleBooks()
        XCTAssertEqual(restored, 1)
        XCTAssertEqual(store.archive.activeID, personal.id)
        XCTAssertEqual(store.archive.current, personal)
        XCTAssertEqual(store.book(existing.id)?.sharing?.userID, existing.owner)
        XCTAssertEqual(store.book(remote.id)?.sharing?.base, remote)

        try await store.disconnectApple()
        XCTAssertNil(store.appleAccount)
        XCTAssertEqual(store.archive, DiaryArchive(books: [personal]))
        XCTAssertEqual(try disk.load(), store.archive)
        let saved = try await credentials.load()
        XCTAssertNil(saved)
        let requests = await http.requests
        try verifyAppleRequest(XCTUnwrap(requests.dropFirst().first), linking: "second")
        for request in requests {
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            XCTAssertFalse(body.contains(personal.id.uuidString))
            XCTAssertFalse(body.contains(personal.title))
        }
    }

    @MainActor
    func testStoreChecksMembershipBeforeRestoringAnIndexedBook() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        try disk.save(DiaryArchive(books: []))
        let other = snapshot(owner: "another-person")
        let index = directoryReply([other.id])
        let invalid = (200, String(decoding: try JSONEncoder().encode(other), as: UTF8.self))
        let http = ScriptedDiaryHTTP([appleReply(), index, (403, "{}"), index, invalid])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let store = DiaryStore(disk: disk, service: service)
        try await store.connectApple(proof, mode: .signIn)
        let restored = try await store.restoreAppleBooks()
        XCTAssertEqual(restored, 0)
        XCTAssertTrue(store.archive.books.isEmpty)
        do {
            _ = try await store.restoreAppleBooks()
            XCTFail("A response without the account's UID must not be imported")
        } catch DiaryServiceError.invalidResponse {}
        XCTAssertEqual(try disk.load(), DiaryArchive(books: []))
        let reads = await http.requests.filter { $0.url == backend.endpoint }
        XCTAssertEqual(reads.count, 2)
        for request in reads {
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["action"] as? String, "read")
            XCTAssertEqual(body["id"] as? String, other.id.uuidString)
        }
    }

    @MainActor
    func testStoreBlocksSignOutWhileSharedEditsArePending() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        var book = try cached(snapshot())
        book.edit(11) { $0.title = "Unsent title" }
        let archive = DiaryArchive(books: [book])
        try disk.save(archive)
        let http = ScriptedDiaryHTTP([refresh, appleReply()])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("guest-token"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        try await store.connectApple(proof, mode: .link(uid: "u1"))
        do {
            try await store.disconnectApple()
            XCTFail("Offline edits must survive a sign-out attempt")
        } catch AppleLoginError.pendingEdits {}
        let account = try await service.appleAccount()
        XCTAssertEqual(account?.uid, "u1")
        XCTAssertEqual(store.archive, archive)
        XCTAssertEqual(try disk.load(), archive)
        XCTAssertFalse(store.accountBusy)
    }

    @MainActor
    func testMixedAccountArchiveCannotBeLinkedOrRecovered() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let archive = try DiaryArchive(books: [cached(snapshot()), cached(snapshot(owner: "u2"))])
        try disk.save(archive)
        let http = ScriptedDiaryHTTP([])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("guest-token"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        XCTAssertThrowsError(try store.appleMode(account: nil))
        XCTAssertThrowsError(try store.appleMode(account: AppleAccount(uid: "u1", user: proof.user, needsLogin: true)))
        do {
            try await store.connectApple(proof, mode: .link(uid: "u1"))
            XCTFail("A mixed archive cannot be attached to a single account")
        } catch AppleLoginError.conflict {}
        let requests = await http.requests
        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(try disk.load(), archive)
        XCTAssertFalse(store.accountBusy)
    }
}

extension DiaryServiceTests {
    @MainActor
    func testRestoredArchiveWithoutKeychainCanOnlyRecoverItsOriginalUID() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let original = snapshot()
        try disk.save(DiaryArchive(books: [try cached(original)]))
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([appleReply(uid: "wrong"), appleReply()])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let store = DiaryStore(disk: disk, service: service)
        for uid in ["wrong", original.owner] {
            do {
                try await store.connectApple(proof, mode: .recover(uid: uid))
                XCTFail("Unrelated sessions cannot take ownership of the archive")
            } catch AppleLoginError.conflict {}
        }
        let previous = try await credentials.load()
        XCTAssertNil(previous)
        try await store.connectApple(proof, mode: .recover(uid: original.owner))
        XCTAssertEqual(store.appleAccount?.uid, original.owner)
        let requests = await http.requests
        XCTAssertEqual(requests.count, 2)
        for request in requests { try verifyAppleRequest(request, recovery: true) }
        try await service.invalidateApple(user: proof.user)
        store.appleAccount = try await service.appleAccount()
        XCTAssertTrue(store.visibleArchive.books.isEmpty)
        XCTAssertFalse(store.sharingAvailable)
        XCTAssertEqual(store.book(original.id)?.sharing?.base, original)
    }

    @MainActor
    func testFailedRestoreRetriesSameBookBeforeAdvancing() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        try disk.save(DiaryArchive(books: []))
        let books = [snapshot(), snapshot()].sorted { $0.id.uuidString < $1.id.uuidString }
        let index = directoryReply(books.map(\.id))
        let success = try books.map { (200, String(decoding: try JSONEncoder().encode($0), as: UTF8.self)) }
        let http = ScriptedDiaryHTTP([appleReply(), index, (503, "{}"), index] + success)
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let store = DiaryStore(disk: disk, service: service)
        try await store.connectApple(proof, mode: .signIn)
        do {
            _ = try await store.restoreAppleBooks()
            XCTFail("A network outage must leave the book eligible for retry")
        } catch DiaryServiceError.unavailable {}
        XCTAssertTrue(store.indexNeedsRetry)
        XCTAssertNil(store.restoreCursor)
        let restored = try await store.restoreAppleBooks()
        XCTAssertEqual(restored, 2)
        XCTAssertFalse(store.indexNeedsRetry)
        XCTAssertEqual(store.archive.books.map(\.id), books.map(\.id))
    }

    @MainActor
    func testStaleDirectoryEntriesDoNotBlockSubsequentRestoreBatches() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        try disk.save(DiaryArchive(books: []))
        let books = (0..<11).map { _ in snapshot() }.sorted { $0.id.uuidString < $1.id.uuidString }
        let directory = directoryReply(books.map(\.id))
        let latest = try XCTUnwrap(books.last)
        let body = try JSONEncoder().encode(latest)
        let replies: [(Int, String)] = [appleReply(), directory] + Array(repeating: (403, "{}"), count: 10)
            + [directory, (200, String(decoding: body, as: UTF8.self))]
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: ScriptedDiaryHTTP(replies))
        let store = DiaryStore(disk: disk, service: service)
        try await store.connectApple(proof, mode: .signIn)
        let first = try await store.restoreAppleBooks()
        XCTAssertEqual(first, 0)
        XCTAssertTrue(store.indexNeedsRetry)
        let second = try await store.restoreAppleBooks()
        XCTAssertEqual(second, 1)
        XCTAssertFalse(store.indexNeedsRetry)
        XCTAssertEqual(store.archive.books.first?.id, latest.id)
    }

    func testSameDevicePreferencesAreIsolatedByAccount() throws {
        let uid = UUID().uuidString
        defer { UserDefaults.diaryPreferences.removeObject(forKey: "diary.local.\(uid)") }
        var book = try cached(snapshot(owner: uid))
        book.paperID = "mint"
        book.sharing?.people["another-member"] = 7
        book.photos = [DiaryPhoto(source: "soda", minute: 65, person: 0, isPick: true)]
        try DiaryLocalPreferences.remember([book], uid: uid)
        let saved = DiaryLocalPreferences.load(uid: uid)
        XCTAssertEqual(saved.people["another-member"], 7)
        book.paperID = nil
        book.photos[0].isPick = false
        DiaryLocalPreferences.load(uid: UUID().uuidString).restore(&book)
        XCTAssertNil(book.paperID)
        XCTAssertTrue(book.picks.isEmpty)
        saved.restore(&book)
        XCTAssertEqual(book.paperID, "mint")
        XCTAssertEqual(book.picks.count, 1)
    }
}
