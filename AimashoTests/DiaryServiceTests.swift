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
    private var beforeReply: (@Sendable () async throws -> Void)?
    private(set) var requests: [URLRequest] = []

    init(_ responses: [(Int, String)]) { self.responses = responses }

    func onNextRequest(_ handler: @escaping @Sendable () async throws -> Void) { beforeReply = handler }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        guard !responses.isEmpty else { throw URLError(.badServerResponse) }
        let (status, json) = responses.removeFirst()
        if let handler = beforeReply {
            beforeReply = nil
            try await handler()
        }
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

    func testDeletionPreviewNeverCreatesANewGuestOrUsesAnotherUID() async throws {
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([refresh])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let saved = try await service.hasSavedAccount()
        XCTAssertFalse(saved)
        do {
            _ = try await service.deletionAccount(expectedUID: nil)
            XCTFail("Preview must not create an anonymous account")
        } catch DiaryServiceError.authentication {}
        let empty = await http.requests
        XCTAssertTrue(empty.isEmpty)
        await credentials.save("guest-refresh")
        let account = try await service.deletionAccount(expectedUID: "u1")
        XCTAssertEqual(account, DiaryDeletionAccount(uid: "u1", appleUser: nil))
        do {
            _ = try await service.deletionAccount(expectedUID: "someone-else")
            XCTFail("A restored diary must not authorize another UID")
        } catch DiaryServiceError.authentication {}
        let requests = await http.requests
        XCTAssertEqual(requests.map { $0.url?.path }, ["/v1/token"])
    }

    func testDeletionRetriesOnlyTheSameAuthenticatedRequestAndRetainsAReceipt() async throws {
        let credentials = TestCredentials("guest-refresh")
        let http = ScriptedDiaryHTTP([refresh, (503, "{}"), (200, #"{"deleted":true}"#)])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let account = try await service.deletionAccount(expectedUID: "u1")
        let receipt = try await service.deleteAccount(account, verification: nil)
        XCTAssertEqual(receipt, DiaryDeletionReceipt(uid: "u1", manualRevocation: false))
        let restored = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let saved = try await restored.deletionReceipt()
        XCTAssertEqual(saved, receipt)
        do {
            _ = try await restored.userID()
            XCTFail("A deletion receipt is not a refresh token")
        } catch DiaryServiceError.authentication {}
        let requests = await http.requests
        XCTAssertEqual(requests.count, 3)
        for request in requests.dropFirst() {
            XCTAssertEqual(request.url?.lastPathComponent, "deleteDiaryAccount")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer second")
            let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
            XCTAssertEqual(body, ["action": "deleteAccount"])
        }
    }

    func testDeletionRelaunchReplaysAnUncertainRequestWithItsOriginalIdentity() async throws {
        for status in [200, 409] {
            let lastReply = status == 200 ? #"{"deleted":true}"# : #"{"error":"shared-account"}"#
            let credentials = TestCredentials("saved")
            let http = ScriptedDiaryHTTP([refresh, (503, "{}"), (503, "{}"), (status, lastReply)])
            let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
            let account = try await service.deletionAccount(expectedUID: "u1")
            do {
                _ = try await service.deleteAccount(account, verification: nil)
                XCTFail("Two failed responses cannot authorize local cleanup")
            } catch DiaryServiceError.unavailable {}
            let pending = try DiaryDeletionReceipt.read(await credentials.load())
            XCTAssertEqual(pending?.pending?.token, "second")
            let restored = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
            if status == 200 {
                let receipt = try await restored.deletionReceipt()
                XCTAssertEqual(receipt, DiaryDeletionReceipt(uid: "u1", manualRevocation: false))
            } else {
                do {
                    _ = try await restored.deletionReceipt()
                    XCTFail("A definitive rejection must preserve the old account")
                } catch DiaryServiceError.sharedAccount {}
                let previous = try await credentials.load()
                XCTAssertEqual(previous, "rotated")
            }
            let requests = await http.requests
            XCTAssertEqual(requests.count, 4)
            for request in requests.dropFirst() {
                XCTAssertEqual(request.url?.lastPathComponent, "deleteDiaryAccount")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer second")
            }
        }
    }

    func testAppleDeletionRequiresNewProofBoundToTheStoredAppleAndFirebaseUsers() async throws {
        let saved = try AppleSession(uid: "u1", user: proof.user, refresh: "apple-refresh").encoded()
        let credentials = TestCredentials(saved)
        let http = ScriptedDiaryHTTP([appleReply(uid: "someone-else")])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let account = try await service.deletionAccount(expectedUID: "u1")
        XCTAssertEqual(account.appleUser, proof.user)
        let wrong = AppleProof(user: "another-apple-id", identityToken: proof.identityToken, nonce: proof.nonce)
        for check in [nil, DiaryAppleVerification(proof: wrong, code: "code"),
                      DiaryAppleVerification(proof: proof, code: "code")] {
            do {
                _ = try await service.deleteAccount(account, verification: check)
                XCTFail("Missing or mismatched credentials should stop before revocation and deletion")
            } catch AppleLoginError.conflict {}
        }
        let requests = await http.requests
        XCTAssertEqual(requests.count, 1)
        try verifyAppleRequest(XCTUnwrap(requests.first), recovery: true)
        let unchanged = try await credentials.load()
        XCTAssertEqual(unchanged, saved)
    }

    func testAppleDeletionRefusesToRevokeOrDeleteAnAccountSharedWithAnotherService() async throws {
        let saved = try AppleSession(uid: "u1", user: proof.user, refresh: "apple-refresh").encoded()
        let credentials = TestCredentials(saved)
        let http = ScriptedDiaryHTTP([appleReply(), (409, #"{"error":"shared-account"}"#)])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let account = try await service.deletionAccount(expectedUID: "u1")
        do {
            _ = try await service.deleteAccount(account, verification: .init(proof: proof, code: "one-time-code"))
            XCTFail("A shared project account must not be deleted")
        } catch DiaryServiceError.sharedAccount {}
        let requests = await http.requests
        XCTAssertEqual(requests.count, 2)
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(requests.last?.httpBody))
        XCTAssertEqual(body, ["action": "checkDeletion"])
        let unchanged = try await credentials.load()
        XCTAssertEqual(unchanged, saved)
    }

    func testAppleDeletionUsesFreshNonceAndRevokesTheOneTimeCodeBeforeDeleting() async throws {
        for status in [200, 400] {
            let session = AppleSession(uid: "u1", user: proof.user, refresh: nil)
            let credentials = TestCredentials(try session.encoded())
            let http = ScriptedDiaryHTTP([appleReply(), (200, #"{"allowed":true}"#), (status, "{}"),
                                          (200, #"{"deleted":true}"#)])
            let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
            let account = try await service.deletionAccount(expectedUID: "u1")
            let verification = DiaryAppleVerification(proof: proof, code: "one-time-code")
            let receipt = try await service.deleteAccount(account, verification: verification)
            XCTAssertEqual(receipt, DiaryDeletionReceipt(uid: "u1", manualRevocation: status != 200))
            let requests = await http.requests
            XCTAssertEqual(requests.count, 4)
            try verifyAppleRequest(XCTUnwrap(requests.first), recovery: true)
            let check = try XCTUnwrap(requests.dropFirst().first)
            XCTAssertEqual(check.url?.lastPathComponent, "deleteDiaryAccount")
            XCTAssertEqual(check.httpMethod, "POST")
            XCTAssertEqual(check.value(forHTTPHeaderField: "Authorization"), "Bearer apple-id")
            let preflight = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(check.httpBody))
            XCTAssertEqual(preflight, ["action": "checkDeletion"])
            let revoke = try XCTUnwrap(requests.dropFirst(2).first)
            XCTAssertEqual(revoke.url?.path, "/v2/accounts:revokeToken")
            let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(revoke.httpBody))
            XCTAssertEqual(body, ["providerId": "apple.com", "tokenType": "3", "token": verification.code,
                                  "idToken": "apple-id"])
            let deletion = try XCTUnwrap(requests.last)
            XCTAssertEqual(deletion.url?.lastPathComponent, "deleteDiaryAccount")
            XCTAssertEqual(deletion.value(forHTTPHeaderField: "Authorization"), "Bearer apple-id")
            let request = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(deletion.httpBody))
            XCTAssertEqual(request, ["action": "deleteAccount"])
        }
    }

    @MainActor
    func testDeletionCleanupResumesFromReceiptAndKeepsPrivateBooksWithoutAnotherNetworkCall() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = DiaryDisk(url: root.appendingPathComponent("diary.json"))
        let uid = UUID().uuidString
        let receipt = DiaryDeletionReceipt(uid: uid, manualRevocation: true)
        let credentials = TestCredentials(try receipt.encoded())
        let http = ScriptedDiaryHTTP([])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let shared = try cached(snapshot(owner: uid))
        var personal = DiaryBook(title: "Keep", date: Date(timeIntervalSince1970: 1_770_000_000), people: [0])
        personal.edit(10) { $0.notes = [DiaryNote(person: 0, body: "Private")] }
        try disk.save(DiaryArchive(books: [shared, personal]))
        let store = DiaryStore(disk: disk, service: service)
        store.rememberBlockedDiary(shared.id, uid: uid)
        store.invitationBookID = shared.id
        DiaryProfile.cache("Name", uid: uid)
        DiaryProfile.cacheAvatar(DiaryAvatar(preset: "avatar-0"), uid: uid, pending: true)
        try await store.resumeAccountCleanup()
        XCTAssertEqual(store.archive.books, [personal])
        XCTAssertEqual(try disk.load()?.books, [personal])
        XCTAssertEqual(store.deletionNotice, receipt)
        XCTAssertNil(store.invitationBookID)
        XCTAssertNil(store.avatarOwnerID)
        XCTAssertNil(DiaryProfile.cachedName(uid: uid))
        XCTAssertNil(DiaryProfile.cachedAvatar(uid: uid).avatar)
        XCTAssertNil(UserDefaults.diaryPreferences.data(forKey: "diary.blocked.\(uid)"))
        let cleared = try await credentials.load()
        XCTAssertNil(cleared)
        try await store.resumeAccountCleanup()
        let requests = await http.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testNotificationTokenRegistrationAndExplicitOptOutAreBoundToTheSameUser() async throws {
        let http = ScriptedDiaryHTTP([signup, (200, #"{"registered":true}"#), (200, #"{"registered":false}"#)])
        let client = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        _ = try await client.userID()
        let install = UUID()
        let device = DiaryDevice(token: Data(repeating: 172, count: 32), language: .ko)
        try await client.setNotifications(device, installation: install, uid: "u1")
        try await client.setNotifications(nil, installation: install, uid: "u1")
        do {
            try await client.setNotifications(device, installation: install, uid: "someone-else")
            XCTFail("Unexpected user change")
        } catch DiaryServiceError.authentication {}
        let requests = await http.requests
        XCTAssertEqual(requests.count, 3)
        for (index, request) in requests.dropFirst().enumerated() {
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(Set(body.keys), ["installation", "device", "action"])
            XCTAssertEqual(body["installation"] as? String, install.uuidString)
            XCTAssertEqual(body["action"] as? String, "notifications")
            if index == 0 {
                XCTAssertEqual((body["device"] as? [String: String])?["locale"], "ko")
            } else { XCTAssertTrue(body["device"] is NSNull) }
        }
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

    func testAppleProfileSavesChosenNameAndRestoresAfterRestart() async throws {
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([
            appleReply(),
            (200, #"{"users":[{"localId":"u1","providerUserInfo":[{"displayName":"Provider Name"}]}]}"#),
            (200, #"{"localId":"u1","displayName":"ゆい"}"#),
            refresh,
            (200, #"{"users":[{"localId":"u1","displayName":"ゆい"}]}"#)
        ])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let uid = try await service.authenticateApple(proof, mode: .signIn)
        let unset = try await service.profileName(uid: uid)
        XCTAssertNil(unset)
        try await service.updateProfileName("ゆい", uid: uid)
        let restored = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let saved = try await restored.profileName(uid: uid)
        XCTAssertEqual(saved, "ゆい")

        let requests = await http.requests
        let profiles = requests.filter { $0.url?.path == "/v1/accounts:lookup" || $0.url?.path == "/v1/accounts:update" }
        XCTAssertEqual(profiles.map { $0.url?.lastPathComponent }, ["accounts:lookup", "accounts:update", "accounts:lookup"])
        let bodies = try profiles.map { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.host, "identitytoolkit.googleapis.com")
            XCTAssertEqual(request.url?.query, "key=test-only-api-key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"), Bundle.main.bundleIdentifier)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        }
        XCTAssertEqual(bodies.compactMap { $0["idToken"] as? String }, ["apple-id", "apple-id", "second"])
        XCTAssertEqual(bodies.compactMap { $0["displayName"] as? String }, ["ゆい"])
        XCTAssertTrue(bodies.allSatisfy { $0["localId"] == nil && $0["providerId"] == nil })
    }

    func testAppleProfileRequiresMatchingActiveAccount() async throws {
        let http = ScriptedDiaryHTTP([signup, appleReply()])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let uid = try await service.userID()
        do {
            _ = try await service.profileName(uid: uid)
            XCTFail("A guest cannot read an Apple profile")
        } catch DiaryServiceError.authentication {}
        _ = try await service.authenticateApple(proof, mode: .link(uid: uid))
        do {
            try await service.updateProfileName(" \n", uid: uid)
            XCTFail("An empty name must never be sent")
        } catch DiaryServiceError.invalidRequest {}
        do {
            try await service.updateProfileName("ゆい", uid: "other")
            XCTFail("A stale screen cannot rename another account")
        } catch DiaryServiceError.authentication {}
        try await service.invalidateApple(user: proof.user)
        do {
            try await service.updateProfileName("ゆい", uid: uid)
            XCTFail("An invalidated session cannot rename its account")
        } catch DiaryServiceError.authentication {}
        let requests = await http.requests
        XCTAssertEqual(requests.count, 2)
    }

    func testAppleProfileRejectsMismatchedAndStaleReplies() async throws {
        let http = ScriptedDiaryHTTP([
            appleReply(),
            (200, #"{"users":[{"localId":"other","displayName":"Other"}]}"#),
            (200, #"{"localId":"u1","displayName":"Other"}"#),
            (200, #"{"users":[{"localId":"u1","displayName":"Old"}]}"#),
            appleReply()
        ])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let uid = try await service.authenticateApple(proof, mode: .signIn)
        do {
            _ = try await service.profileName(uid: uid)
            XCTFail("A response must belong to the signed-in user")
        } catch DiaryServiceError.invalidResponse {}
        do {
            try await service.updateProfileName("ゆい", uid: uid)
            XCTFail("Only the confirmed name can be cached")
        } catch DiaryServiceError.invalidResponse {}

        let credential = proof
        await http.onNextRequest {
            try await service.signOutApple(uid: uid)
            _ = try await service.authenticateApple(credential, mode: .signIn)
        }
        do {
            _ = try await service.profileName(uid: uid)
            XCTFail("Even a login with the same UID must invalidate the previous session's response")
        } catch DiaryServiceError.authentication {}
    }

    func testAppleProfileRetriesExpiredTokenOnceWithSameUID() async throws {
        let expired = (400, #"{"error":{"message":"INVALID_ID_TOKEN"}}"#)
        let http = ScriptedDiaryHTTP([appleReply(), expired, refresh, expired])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let uid = try await service.authenticateApple(proof, mode: .signIn)
        do {
            try await service.updateProfileName("하늘", uid: uid)
            XCTFail("A second authentication failure must not start a new session")
        } catch DiaryServiceError.authentication {}
        let requests = await http.requests
        let updates = try requests.filter { $0.url?.path == "/v1/accounts:update" }.map { request in
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        }
        XCTAssertEqual(updates.compactMap { $0["idToken"] as? String }, ["apple-id", "second"])
        XCTAssertEqual(updates.compactMap { $0["displayName"] as? String }, ["하늘", "하늘"])
    }

    @MainActor
    func testSlowAvatarWriteCannotReplaceANewerChoice() async throws {
        let uid = UUID().uuidString
        defer { DiaryProfile.clearAvatar(uid: uid) }
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let sun = (200, #"{"avatar":{"preset":"sticker-sun"}}"#)
        let heart = (200, #"{"avatar":{"preset":"sticker-heart"}}"#)
        let http = ScriptedDiaryHTTP([appleReply(uid: uid), sun, heart, heart])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let store = DiaryStore(disk: disk, service: service)
        try await store.connectApple(proof, mode: .signIn)
        let latest = DiaryAvatar(preset: "sticker-heart")
        store.chooseAvatar(DiaryAvatar(preset: "sticker-sun"), uid: uid)
        await http.onNextRequest { await store.chooseAvatar(latest, uid: uid) }
        await store.refreshAvatars(focus: nil)
        XCTAssertTrue(store.avatarPending)
        XCTAssertEqual(store.avatars[0], latest)
        await store.refreshAvatars(focus: nil)
        XCTAssertFalse(store.avatarPending)
        XCTAssertEqual(DiaryProfile.cachedAvatar(uid: uid).avatar, latest)
    }

    @MainActor
    func testOfflineAvatarIsRetriedOnceWhenTwoViewsRefreshAfterRelaunch() async throws {
        let uid = UUID().uuidString
        defer { DiaryProfile.clearAvatar(uid: uid) }
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let selected = (200, #"{"avatar":{"preset":"sticker-sun"}}"#)
        let http = ScriptedDiaryHTTP([appleReply(uid: uid), (503, "{}"), selected, selected, selected])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let original = DiaryStore(disk: disk, service: service)
        try await original.connectApple(proof, mode: .signIn)
        let icon = DiaryAvatar(preset: "sticker-sun")
        original.chooseAvatar(icon, uid: uid)
        await original.refreshAvatars(focus: nil)
        XCTAssertTrue(original.avatarPending)

        let restored = DiaryStore(disk: disk, service: service)
        restored.appleAccount = original.appleAccount
        XCTAssertEqual(restored.avatars[0], icon)
        XCTAssertTrue(restored.avatarPending)
        let first = Task { await restored.refreshAvatars(focus: nil) }
        let second = Task { await restored.refreshAvatars(focus: nil) }
        await first.value
        await second.value
        XCTAssertFalse(restored.avatarPending)
        XCTAssertEqual(restored.avatars[0], icon)
        let actions = try await http.requests.filter { $0.url == backend.endpoint }.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.httpBody)) as? [String: Any])["action"] as? String
        }
        XCTAssertEqual(actions.filter { $0 == "setAvatar" }.count, 2)
    }

    func testAvatarSelectionUsesOnlyTheCurrentAccountAndResetsWithExplicitNull() async throws {
        let empty = (200, #"{"avatar":null}"#)
        let selected = (200, #"{"avatar":{"preset":"sticker-sun"}}"#)
        let members = (200, #"{"avatars":[{"uid":"u1","avatar":{"preset":"sticker-sun"}},{"uid":"u2","avatar":null}]}"#)
        let http = ScriptedDiaryHTTP([signup, empty, (401, "{}"), refresh, selected, members, empty])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let uid = try await service.userID()
        let first = try await service.avatar(uid: uid)
        XCTAssertNil(first)
        let icon = DiaryAvatar(preset: "sticker-sun")
        try await service.setAvatar(icon, uid: uid)
        let bookID = UUID()
        let icons = try await service.avatars(id: bookID, uid: uid)
        XCTAssertEqual(icons, [uid: icon])
        try await service.setAvatar(nil, uid: uid)

        let requests = await http.requests.filter { $0.url == backend.endpoint }
        let bodies = try requests.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.httpBody)) as? [String: Any])
        }
        XCTAssertEqual(bodies.compactMap { $0["action"] as? String }, ["avatar", "setAvatar", "setAvatar", "avatars", "setAvatar"])
        XCTAssertTrue(bodies.allSatisfy { $0["uid"] == nil })
        XCTAssertEqual(bodies.compactMap { $0["id"] as? String }, [bookID.uuidString])
        XCTAssertEqual(bodies.compactMap { $0["avatar"] as? [String: String] },
                       Array(repeating: ["preset": "sticker-sun"], count: 2))
        XCTAssertTrue(bodies.last?["avatar"] is NSNull)
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer second")
    }

    func testAvatarRejectsInvalidInputAndAccountChanges() async throws {
        let http = ScriptedDiaryHTTP([appleReply(), (200, #"{"avatar":{"preset":"avatar-0"}}"#), appleReply()])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let uid = try await service.authenticateApple(proof, mode: .signIn)
        for invalid in [DiaryAvatar(preset: "https://example.org/photo.jpg"), DiaryAvatar(jpeg: Data([0, 1]))] {
            do {
                try await service.setAvatar(invalid, uid: uid)
                XCTFail("Only known artwork or a validated thumbnail can be sent")
            } catch DiaryServiceError.invalidRequest {}
        }
        do {
            try await service.setAvatar(nil, uid: "other")
            XCTFail("A stale screen cannot reset another account's avatar")
        } catch DiaryServiceError.authentication {}
        let credential = proof
        await http.onNextRequest {
            try await service.signOutApple(uid: uid)
            _ = try await service.authenticateApple(credential, mode: .signIn)
        }
        do {
            _ = try await service.avatar(uid: uid)
            XCTFail("A previous session's reply cannot affect the new login")
        } catch DiaryServiceError.authentication {}
        let calls = await http.requests.filter { $0.url == backend.endpoint }
        XCTAssertEqual(calls.count, 1)
    }

    func testAvatarRejectsMalformedOrUnconfirmedServerValues() async throws {
        let badAvatars = [
            #"{}"#, #"{"avatar":{"preset":"unknown"}}"#, #"{"avatar":{"jpeg":"SGk="}}"#,
            #"{"avatar":{"preset":"avatar-1","jpeg":null}}"#
        ]
        let badGroups = [
            #"{"avatars":[{"uid":"other","avatar":null}]}"#,
            #"{"avatars":[{"uid":"u1","avatar":null},{"uid":"u1","avatar":null}]}"#,
            #"{"avatars":[{"uid":"u1"}]}"#
        ]
        let replies = (badAvatars + badGroups + [#"{"avatar":{"preset":"avatar-2"}}"#]).map { (200, $0) }
        let http = ScriptedDiaryHTTP([signup] + replies)
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let uid = try await service.userID()
        for _ in badAvatars {
            do {
                _ = try await service.avatar(uid: uid)
                XCTFail("Unexpected responses must not reset or replace the cached avatar")
            } catch DiaryServiceError.invalidResponse {}
        }
        for _ in badGroups {
            do {
                _ = try await service.avatars(id: UUID(), uid: uid)
                XCTFail("Expected a complete, distinct set of members including this account")
            } catch DiaryServiceError.invalidResponse {}
        }
        do {
            try await service.setAvatar(DiaryAvatar(preset: "avatar-1"), uid: uid)
            XCTFail("The server must confirm the selected icon")
        } catch DiaryServiceError.invalidResponse {}
    }

    #if DEBUG
    func testOfflineProfileRestoresIconAndResetAcrossRelaunch() async throws {
        let service = FirebaseDiaryService.forTestingProfile()
        let uid = try await service.userID()
        let icon = DiaryAvatar(preset: "sticker-camera")
        try await service.setAvatar(icon, uid: uid)
        let restored = FirebaseDiaryService.forTestingProfile()
        let saved = try await restored.avatar(uid: uid)
        XCTAssertEqual(saved, icon)
        try await restored.setAvatar(nil, uid: uid)
        let reset = try await service.avatar(uid: uid)
        XCTAssertNil(reset)
    }

    func testOfflineProfileStartsEmptyAndKeepsNameDuringSession() async throws {
        let service = FirebaseDiaryService.forTestingProfile()
        let account = try await service.appleAccount()
        let uid = try XCTUnwrap(account?.uid)
        let original = try await service.profileName(uid: uid)
        XCTAssertNil(original)
        try await service.updateProfileName("봄", uid: uid)
        let saved = try await service.profileName(uid: uid)
        XCTAssertEqual(saved, "봄")
        let books = try await service.directory(ids: [], uid: uid)
        XCTAssertTrue(books.isEmpty)
    }
    #endif

    func testConfigurationRequiresValidKeyAndHasFixedOrigin() {
        for key in ["", "$(AIMASHO_FIREBASE_API_KEY)", "test-only-api-key&project=another"] {
            XCTAssertNil(DiaryBackend.production(apiKey: key))
        }
        XCTAssertEqual(backend.endpoint.absoluteString, "https://asia-northeast1-aimasho.cloudfunctions.net/sharedDiary")
    }

    func testFriendInvitesUseExistingDiaryAndVerifiedSourceWithoutNamesOrLocalIDs() async throws {
        let http = ScriptedDiaryHTTP([signup, (200, #"{"recipients":["earlier","friend"]}"#)])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let uid = try await service.userID()
        let target = UUID()
        let friend = DiaryRecipient(uid: "friend", sourceID: UUID())
        do {
            _ = try await service.inviteFriends(id: target, uid: "another", friends: [friend])
            XCTFail("An outdated account must not invite anyone")
        } catch DiaryServiceError.authentication {}
        let recipients = try await service.inviteFriends(id: target, uid: uid, friends: [friend])
        XCTAssertEqual(recipients, ["earlier", "friend"])
        let requests = await http.requests
        XCTAssertEqual(requests.count, 2)
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.url, backend.endpoint)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["action", "id", "friends"])
        XCTAssertEqual(json["action"] as? String, "inviteFriends")
        XCTAssertEqual(json["id"] as? String, target.uuidString)
        XCTAssertEqual(json["friends"] as? [[String: String]], [["uid": friend.uid, "sourceID": friend.sourceID.uuidString]])
    }

    func testPendingInvitationRepliesMustFitOneDiaryAndExcludeSelf() async throws {
        let invalid = [[""], ["friend", "friend"], ["u1"], (1...8).map { "friend-\($0)" }]
        let replies = try invalid.map { (200, String(decoding: try JSONEncoder().encode(["recipients": $0]), as: UTF8.self)) }
        let http = ScriptedDiaryHTTP([signup] + replies)
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let uid = try await service.userID()
        for _ in invalid {
            do {
                _ = try await service.pending(id: UUID(), uid: uid)
                XCTFail("Never display an inconsistent recipient list")
            } catch DiaryServiceError.invalidResponse {}
        }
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
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Diary-Multi-Day"), "1")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        }
        XCTAssertEqual(bodies.map { $0["action"] as? String },
                       ["create", "join", "read", "read", "add", "retime", "edit", "remove", "image"])
        guard bodies.count == 9 else { return }
        XCTAssertEqual(bodies[0]["date"] as? Int, book.date)
        XCTAssertNil(bodies[0]["place"])
        XCTAssertEqual(Set(bodies[1].keys), ["action", "name", "token"])
        XCTAssertNil(bodies[2]["revision"])
        XCTAssertEqual(bodies[3]["revision"] as? Int, 2)
        XCTAssertEqual(bodies[4]["photoID"] as? String, photo.uuidString)
        XCTAssertEqual(bodies[4]["jpeg"] as? String, "AQID")
        XCTAssertNil(bodies[4]["place"])
        XCTAssertNil(bodies[4]["dayOffset"])
        XCTAssertEqual(bodies[5]["minute"] as? Int, 759)
        XCTAssertNil(bodies[5]["place"])
        XCTAssertNil(bodies[5]["dayOffset"])
        XCTAssertEqual((bodies[6]["scene"] as? [String: Any])?["hour"] as? Int, 12)
        XCTAssertEqual(bodies[7]["id"] as? String, id.uuidString)
        XCTAssertEqual(Set(bodies[8].keys), ["action", "id", "photoID"])
    }

    func testPhotoDayOffsetWireFormatPreservesWallClockAndExplicitReset() async throws {
        let id = UUID(), photo = UUID()
        let reply = #"{"id":"\#(id)","title":"Trip","date":1770000000,"dayZone":"Asia/Tokyo","owner":"u1","revision":2,"members":[{"uid":"u1","name":"Alex"}],"photos":[{"id":"\#(photo)","minute":32,"uid":"u1","dayOffset":1}],"scenes":[{"hour":0,"dayOffset":1,"title":"Night","notes":[],"stickers":[]}]}"#
        let http = ScriptedDiaryHTTP([signup] + Array(repeating: (200, reply), count: 3))
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let received = try await service.add(id: id, photoID: photo, minute: 32, jpeg: Data([1]), dayOffset: 1)
        XCTAssertEqual(received.photos.first?.hourKey, 24)
        let scene = try XCTUnwrap(received.scenes.first)
        XCTAssertEqual(scene.hourKey, 24)
        _ = try await service.edit(id: id, revision: 2, scene: scene)
        _ = try await service.retime(id: id, photoID: photo, minute: 32, dayOffset: 0)
        let requests = await http.requests.filter { $0.url == backend.endpoint }
        let bodies = try requests.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.httpBody)) as? [String: Any])
        }
        XCTAssertEqual(bodies.compactMap { $0["minute"] as? Int }, [32, 32])
        XCTAssertEqual(bodies.compactMap { $0["dayOffset"] as? Int }, [1, 0])
        let edited = try XCTUnwrap(bodies.compactMap { $0["scene"] as? [String: Any] }.first)
        XCTAssertEqual(edited["hour"] as? Int, 0)
        XCTAssertEqual(edited["dayOffset"] as? Int, 1)
    }

    func testPhotoAndPagePlaceWireFormatDistinguishesClearingFromOmission() async throws {
        let id = UUID(), photo = UUID()
        var scene = SharedScene(hour: 10, title: "", notes: [], stickers: [], pagePlaces: [0: "駅", 1: "公園"])
        let book = SharedSnapshot(id: id, title: "Trip", date: 1770000000, dayZone: "Asia/Tokyo", owner: "u1",
                                  revision: 2, members: [SharedMember(uid: "u1", name: "Alex")],
                                  photos: [SharedPhoto(id: photo, minute: 620, uid: "u1", place: "橋")], scenes: [scene])
        let result = (200, String(decoding: try JSONEncoder().encode(book), as: UTF8.self))
        let http = ScriptedDiaryHTTP([signup] + Array(repeating: result, count: 5))
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let received = try await service.add(id: id, photoID: photo, minute: 620, jpeg: Data([1]), place: "橋")
        XCTAssertEqual(received, book)
        _ = try await service.retime(id: id, photoID: photo, minute: 620, place: "港")
        _ = try await service.retime(id: id, photoID: photo, minute: 620, place: "")
        _ = try await service.edit(id: id, revision: 3, scene: scene)
        scene.pagePlaces = [:]
        _ = try await service.edit(id: id, revision: 4, scene: scene)
        let requests = await http.requests.filter { $0.url == backend.endpoint }
        let bodies = try requests.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.httpBody)) as? [String: Any])
        }
        XCTAssertEqual(bodies.compactMap { $0["place"] as? String }, ["橋", "港", ""])
        let maps = bodies.compactMap { ($0["scene"] as? [String: Any])?["pagePlaces"] as? [String: String] }
        XCTAssertEqual(maps, [["0": "駅", "1": "公園"], [:]])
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

    @MainActor
    func testSharedAlbumEditIsRevisionBoundAndPreservesOfflineChanges() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        var state = snapshot()
        state.place = "Kyoto"
        var original = try cached(state)
        original.edit(10) { $0.title = "Offline" }
        original.paperID = "dusk"
        try disk.save(DiaryArchive(books: [original]))
        var renamed = state
        renamed.title = "Beach"
        renamed.revision = 2
        let response = (200, String(decoding: try JSONEncoder().encode(renamed), as: UTF8.self))
        let http = ScriptedDiaryHTTP([refresh, response])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("saved"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        try await store.updateSharedAlbum(original, title: " Beach ", date: original.calendarDate())
        let saved = try XCTUnwrap(disk.load()?.current)
        XCTAssertEqual(saved.title, "Beach")
        XCTAssertEqual(saved.place, "Kyoto")
        XCTAssertEqual(saved.dayZone, "Asia/Tokyo")
        XCTAssertEqual(saved.date, original.date)
        XCTAssertEqual(saved.sharing?.base, renamed)
        XCTAssertEqual(saved.scene(at: 10).title, "Offline")
        XCTAssertTrue(saved.hasPendingEdits)
        XCTAssertEqual(saved.paperID, "dusk")

        do {
            try await store.updateSharedAlbum(original, title: "Stale", date: original.calendarDate())
            XCTFail("A stale editor must reopen the latest album")
        } catch DiaryServiceError.conflict {}
        let requests = await http.requests.filter { $0.url == backend.endpoint }
        XCTAssertEqual(requests.count, 1)
        let bytes = try XCTUnwrap(requests.first?.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["action", "id", "title", "date", "dayZone", "revision"])
        XCTAssertEqual(body["action"] as? String, "updateAlbum")
        XCTAssertEqual(body["id"] as? String, state.id.uuidString)
        XCTAssertEqual(body["title"] as? String, "Beach")
        XCTAssertEqual(body["date"] as? Int, 1_770_000_000)
        XCTAssertEqual(body["dayZone"] as? String, "Asia/Tokyo")
        XCTAssertEqual(body["revision"] as? Int, 1)
    }

    @MainActor
    func testPlaceOnlyEditAndRemovalRequireAnExplicitWrite() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let state = snapshot()
        let original = try cached(state)
        try disk.save(DiaryArchive(books: [original]))
        var added = state
        added.revision = 2
        added.place = "Seoul"
        var cleared = state
        cleared.revision = 3
        let replies = try [added, cleared].map { (200, String(decoding: try JSONEncoder().encode($0), as: UTF8.self)) }
        let http = ScriptedDiaryHTTP([refresh] + replies)
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("saved"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        let day = original.calendarDate()

        do {
            try await store.updateSharedAlbum(original, title: state.title, date: day, place: "Two\nlines")
            XCTFail("Invalid places must be rejected before uploading")
        } catch DiaryServiceError.invalidRequest {}
        try await store.updateSharedAlbum(original, title: state.title, date: day, place: " Seoul ")
        let current = try XCTUnwrap(disk.load()?.current)
        XCTAssertEqual(current.place, "Seoul")
        XCTAssertEqual(current.sharing?.base, added)
        do {
            try await store.updateSharedAlbum(original, title: state.title, date: day, place: "")
            XCTFail("An older copy must not clear a newer place")
        } catch DiaryServiceError.conflict {}
        try await store.updateSharedAlbum(current, title: state.title, date: day, place: "Seoul ")
        try await store.updateSharedAlbum(current, title: state.title, date: day, place: "  ")
        let saved = try XCTUnwrap(disk.load()?.current)
        XCTAssertNil(saved.place)
        XCTAssertEqual(saved.sharing?.base, cleared)
        let requests = await http.requests.filter { $0.url == backend.endpoint }
        let places = try requests.map { request -> String in
            let data = try XCTUnwrap(request.httpBody)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(body["place"] as? String)
        }
        XCTAssertEqual(places, ["Seoul", ""])
    }

    @MainActor
    func testOnlyMatchingDeleteAcknowledgementRemovesAlbumAndNeverWithPendingEdits() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let original = try cached(snapshot())
        let other = try cached(snapshot())
        try disk.save(DiaryArchive(books: [original, other]))
        let http = ScriptedDiaryHTTP([refresh, (200, #"{"deleted":true,"id":"\#(other.id)"}"#),
                                       (200, #"{"deleted":true,"id":"\#(original.id)"}"#)])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("saved"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        XCTAssertTrue(store.update { $0.edit(12) { $0.title = "Unsent" } })
        do {
            try await store.deleteSharedAlbum(original)
            XCTFail("Unsent changes must not be discarded")
        } catch DiaryServiceError.conflict {}
        XCTAssertTrue(store.update { $0.edit(12) { $0.title = "" } })
        do {
            try await store.deleteSharedAlbum(original)
            XCTFail("A reply for another album must not delete either album")
        } catch DiaryServiceError.invalidResponse {}
        XCTAssertEqual(store.archive.books, [original, other])
        try await store.deleteSharedAlbum(original)
        XCTAssertEqual(store.archive.books, [other])
        XCTAssertEqual(try disk.load()?.current, other)
        let requests = await http.requests.filter { $0.url == backend.endpoint }
        XCTAssertEqual(requests.count, 2)
        let data = try XCTUnwrap(requests.last?.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["action", "id", "revision"])
        XCTAssertEqual(body["action"] as? String, "deleteAlbum")
        XCTAssertEqual(body["id"] as? String, original.id.uuidString)
        XCTAssertEqual(body["revision"] as? Int, 1)
    }

    @MainActor
    func testStaleAlbumDeleteRefreshesLatestVersionWithoutRepeatingDeletion() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        var state = snapshot()
        let original = try cached(state)
        try disk.save(DiaryArchive(books: [original]))
        state.revision += 1
        state.title = "Updated on another device"
        let latest = (200, String(decoding: try JSONEncoder().encode(state), as: UTF8.self))
        let http = ScriptedDiaryHTTP([refresh, (409, "{}"), latest])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("saved"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        do {
            try await store.deleteSharedAlbum(original)
            XCTFail("Deletion needs a new confirmation")
        } catch DiaryServiceError.conflict {}
        XCTAssertEqual(store.archive.current?.sharing?.base, state)
        let actions = try await http.requests.filter { $0.url == backend.endpoint }.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.httpBody)) as? [String: Any])["action"] as? String
        }
        XCTAssertEqual(actions, ["deleteAlbum", "read"])
    }

    @MainActor
    func testDeletingLastSharedAlbumKeepsTheGuestsOwnProfileIcon() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let original = try cached(snapshot())
        try disk.save(DiaryArchive(books: [original]))
        let uid = try XCTUnwrap(original.sharing?.userID)
        let guest = DiaryProfile.cachedAvatar(uid: nil)
        let prior = DiaryProfile.cachedAvatar(uid: uid)
        defer {
            DiaryProfile.cacheAvatar(guest.avatar, uid: nil, pending: guest.pending)
            DiaryProfile.cacheAvatar(prior.avatar, uid: uid, pending: prior.pending)
        }
        let chosen = DiaryAvatar(preset: "sticker-sun")
        DiaryProfile.clearAvatar(uid: nil)
        DiaryProfile.cacheAvatar(chosen, uid: uid, pending: false)
        let http = ScriptedDiaryHTTP([refresh, (200, #"{"deleted":true,"id":"\#(original.id)"}"#)])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("saved"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        try await store.deleteSharedAlbum(original)
        XCTAssertEqual(store.avatars[0], chosen)
        XCTAssertEqual(DiaryStore(disk: disk, service: service).avatars[0], chosen)
    }

    @MainActor
    func testOnlyExplicitServerTombstoneRemovesCachedAlbumDuringLongPoll() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let original = try cached(snapshot())
        try disk.save(DiaryArchive(books: [original]))
        let http = ScriptedDiaryHTTP([refresh, (403, #"{"error":"forbidden"}"#),
                                      (410, #"{"error":"invalid-invite"}"#), (410, #"{"error":"album-deleted"}"#)])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("saved"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        for expected in [DiaryServiceError.forbidden, .invalidInvite] {
            do {
                try await store.syncOnce(id: original.id, wait: true)
                XCTFail("The failure should be reported")
            } catch let error as DiaryServiceError {
                XCTAssertEqual(error, expected)
            }
            XCTAssertEqual(store.archive.current, original)
        }
        try await store.syncOnce(id: original.id, wait: true)
        XCTAssertNil(store.archive.current)
        XCTAssertNil(try disk.load()?.current)
    }

    private func directoryReply(_ ids: [UUID]) -> (Int, String) {
        let values = ids.map { #"{"stringValue":"\#($0.uuidString)"}"# }.joined(separator: ",")
        let name = "projects/aimasho/databases/(default)/documents/users/u1"
        return (200, #"{"name":"\#(name)","fields":{"diaryBookIDs":{"arrayValue":{"values":[\#(values)]}}}}"#)
    }

    @MainActor
    func testUnblockRestoresAppleDiarySkippedOnAnotherDevice() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        var remote = snapshot()
        remote.members.append(SharedMember(uid: "peer", name: "Ren"))
        let directory = directoryReply([remote.id])
        let read = (200, String(decoding: try JSONEncoder().encode(remote), as: UTF8.self))
        let http = ScriptedDiaryHTTP([appleReply(), (200, #"{"blocked":[{"uid":"peer","name":"Ren"}]}"#),
                                      directory, (410, #"{"error":"blocked"}"#), (200, #"{"blocked":[]}"#),
                                      directory, read])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(), http: http)
        let store = DiaryStore(disk: disk, service: service)
        defer { store.clearBlockCache(uid: remote.owner) }
        try await store.connectApple(proof, mode: .signIn)
        try await store.refreshBlockedUsers()
        let restored = try await store.restoreAppleBooks()
        XCTAssertEqual(restored, 0)
        XCTAssertFalse(store.indexNeedsRetry)
        XCTAssertTrue(store.archive.books.isEmpty)
        try await store.changeBlock(targetUID: "peer", uid: remote.owner, in: nil)
        XCTAssertEqual(store.book(remote.id)?.sharing?.base, remote)
        XCTAssertFalse(store.indexNeedsRetry)
    }

    @MainActor
    func testSignOutOfBlockedDiarySavesOnlyUnsentContributions() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        var snapshot = snapshot()
        snapshot.members.append(SharedMember(uid: "peer", name: "Ren"))
        snapshot.scenes = [SharedScene(hour: 9, title: "Shared title", notes: [], stickers: [])]
        var book = try DiaryBook.reconciled(snapshot, userID: snapshot.owner, people: ["u1": 0, "peer": 4],
                                            sources: [:], local: nil)
        book.edit(10) { $0.notes = [DiaryNote(person: 0, body: "Offline")] }
        try disk.save(DiaryArchive(books: [book]))
        let http = ScriptedDiaryHTTP([refresh, (200, #"{"blocked":[{"uid":"peer","name":"Ren"}]}"#),
                                      (200, #"{"writeResults":[{}]}"#), directoryReply([book.id])])
        let saved = try AppleSession(uid: "u1", user: proof.user, refresh: "apple-refresh").encoded()
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(saved), http: http)
        let store = DiaryStore(disk: disk, service: service)
        defer { store.clearBlockCache(uid: snapshot.owner) }
        store.appleAccount = try await service.appleAccount()
        try await store.refreshBlockedUsers()
        XCTAssertTrue(store.hasHiddenPendingEdits)
        try await store.disconnectApple()
        let draft = try XCTUnwrap(store.archive.current)
        XCTAssertNil(draft.sharing)
        XCTAssertNotEqual(draft.title, snapshot.title)
        XCTAssertEqual(draft.people, [0])
        XCTAssertNil(draft.scenes[9])
        XCTAssertEqual(draft.scene(at: 10).notes.map(\.body), ["Offline"])
        XCTAssertEqual(try disk.load()?.books, [draft])
        XCTAssertFalse(store.hasHiddenPendingEdits)
    }

    @MainActor
    func testStoreLinksGuestRestoresSharedBooksAndKeepsActivePrivateDiaryOnSignOut() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let personal = DiaryBook(title: "My private day", date: Date(timeIntervalSince1970: 1_770_000_000), people: [0])
        let existing = snapshot()
        var remote = snapshot()
        remote.place = "Yokohama"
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
        XCTAssertEqual(store.book(remote.id)?.place, "Yokohama")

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
            XCTAssertFalse(body.contains("Yokohama"))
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
    func testPreviouslyMixedArchiveStillSyncsOnlyTheSignedInUsersBook() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let mine = snapshot(), other = snapshot(owner: "u2")
        try disk.save(DiaryArchive(books: [try cached(mine), try cached(other)]))
        var newer = mine
        newer.revision += 1
        let read = (200, String(decoding: try JSONEncoder().encode(newer), as: UTF8.self))
        let http = ScriptedDiaryHTTP([refresh, read])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials("guest-token"), http: http)
        let store = DiaryStore(disk: disk, service: service)
        try await store.syncOnce(id: mine.id)
        XCTAssertEqual(store.book(mine.id)?.sharing?.base, newer)
        do {
            try await store.syncOnce(id: other.id)
            XCTFail("The other account's diary must not sync")
        } catch DiaryServiceError.authentication {}
        XCTAssertEqual(store.book(other.id)?.sharing?.base, other)
        let requests = await http.requests
        XCTAssertEqual(requests.count, 2)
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
    private func consentFixture() throws -> (DiaryDisk, UserDefaults) {
        let suite = "DiaryConsentTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        return (DiaryDisk(url: url), defaults)
    }

    @MainActor
    func testConsentPreventsGuestSignupAndPreviewUntilAcceptedAndSurvivesRestart() async throws {
        let (disk, defaults) = try consentFixture()
        let personal = DiaryBook(title: "Private", date: .now, people: [0])
        try disk.save(DiaryArchive(books: [personal]))
        let preview = DiaryPreview(id: UUID(), title: "Trip", memberCount: 2, joined: false, redeemed: false,
                                   expiresAt: 2_100_000_000)
        let reply = String(decoding: try JSONEncoder().encode(preview), as: UTF8.self)
        let http = ScriptedDiaryHTTP([signup, (200, reply)])
        let credentials = TestCredentials()
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let store = DiaryStore(disk: disk, service: service, consentPreferences: defaults)
        XCTAssertTrue(store.requiresConsent)
        XCTAssertNil(store.service)
        XCTAssertEqual(store.visibleArchive.current?.id, personal.id)
        let token = String(repeating: "a", count: 43)
        let operations: [@MainActor () async throws -> Void] = [
            { _ = try await store.previewShared(token: token) },
            { _ = try await store.joinShared(token: token, name: "Alex") },
            { _ = try await store.createShared(title: "Trip", date: .now, name: "Alex") },
            { try await store.enableSharing(personal, name: "Alex") }
        ]
        for operation in operations {
            do {
                try await operation()
                XCTFail("Sharing must wait for consent")
            } catch DiaryServiceError.notConfigured {}
        }
        let before = await http.requests
        XCTAssertTrue(before.isEmpty)
        let tokenBefore = try await credentials.load()
        XCTAssertNil(tokenBefore)
        XCTAssertNil(store.consentReceipt)

        store.acceptConsent()
        let receipt = try XCTUnwrap(store.consentReceipt)
        XCTAssertNil(receipt.appleUID)
        XCTAssertEqual(receipt.termsVersion, DiaryConsentReceipt.terms)
        XCTAssertEqual(receipt.collectionVersion, DiaryConsentReceipt.collection)
        let restored = DiaryStore(disk: disk, service: service, consentPreferences: defaults)
        XCTAssertFalse(restored.requiresConsent)
        XCTAssertEqual(restored.consentReceipt, receipt)
        let result = try await restored.previewShared(token: token)
        XCTAssertEqual(result, preview)
        let requests = await http.requests
        XCTAssertEqual(requests.map { $0.url?.lastPathComponent }, ["accounts:signUp", "sharedDiary"])
        XCTAssertEqual(restored.archive.books.map(\.id), [personal.id])
    }

    @MainActor
    func testConsentFollowsAppleSignInButDoesNotAuthorizeAnotherAccountOrSurviveSignOut() async throws {
        let (disk, defaults) = try consentFixture()
        let http = ScriptedDiaryHTTP([appleReply()])
        let credentials = TestCredentials()
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let store = DiaryStore(disk: disk, service: service, consentPreferences: defaults)
        do {
            try await store.connectApple(proof, mode: .signIn)
            XCTFail("Apple sign-in must wait for consent")
        } catch AppleLoginError.busy {}
        XCTAssertNil(store.appleAccount)
        XCTAssertFalse(store.accountBusy)
        let before = await http.requests
        XCTAssertTrue(before.isEmpty)
        store.acceptConsent()
        let original = try XCTUnwrap(store.consentReceipt)
        try await store.connectApple(proof, mode: .signIn)
        XCTAssertFalse(store.requiresConsent)
        XCTAssertEqual(store.consentReceipt?.appleUID, "u1")
        XCTAssertEqual(store.consentReceipt?.acceptedAt, original.acceptedAt)

        let restored = DiaryStore(disk: disk, service: service, consentPreferences: defaults)
        XCTAssertTrue(restored.requiresConsent, "An Apple receipt cannot authorize a guest")
        restored.appleAccount = AppleAccount(uid: "other", user: "other-apple", needsLogin: false)
        XCTAssertTrue(restored.requiresConsent)
        XCTAssertNil(restored.service)
        restored.appleAccount = try await service.appleAccount()
        XCTAssertFalse(restored.requiresConsent)
        try await restored.disconnectApple()
        XCTAssertNil(restored.consentReceipt)
        let next = DiaryStore(disk: disk, service: service, consentPreferences: defaults)
        XCTAssertTrue(next.requiresConsent)
        XCTAssertNil(next.consentReceipt)
        let requests = await http.requests
        XCTAssertEqual(requests.count, 1)
        try verifyAppleRequest(XCTUnwrap(requests.first))
    }

    @MainActor
    func testDecliningRenewalDoesNotUploadDiaryIDsOnSignOut() async throws {
        let (disk, defaults) = try consentFixture()
        let book = try cached(snapshot())
        try disk.save(DiaryArchive(books: [book]))
        let account = AppleSession(uid: "u1", user: proof.user, refresh: "saved")
        let http = ScriptedDiaryHTTP([])
        let service = FirebaseDiaryService(backend: backend, credentials: TestCredentials(try account.encoded()), http: http)
        DiaryConsentReceipt(collectionVersion: "old", appleUID: account.uid).save(in: defaults)
        let store = DiaryStore(disk: disk, service: service, consentPreferences: defaults)
        store.appleAccount = account.account
        XCTAssertTrue(store.requiresConsent)
        try await store.disconnectApple()
        let requests = await http.requests
        XCTAssertTrue(requests.isEmpty)
        XCTAssertNil(store.consentReceipt)
        XCTAssertNil(store.appleAccount)
    }

    @MainActor
    func testExistingGuestCanDeleteWithoutConsentingToSync() async throws {
        let (disk, defaults) = try consentFixture()
        let book = try cached(snapshot())
        try disk.save(DiaryArchive(books: [book]))
        let credentials = TestCredentials("guest-refresh")
        let http = ScriptedDiaryHTTP([refresh, (200, #"{"deleted":true}"#)])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let store = DiaryStore(disk: disk, service: service, consentPreferences: defaults)
        XCTAssertTrue(store.requiresConsent)
        XCTAssertTrue(store.visibleArchive.books.isEmpty)
        XCTAssertEqual(store.archive.current?.id, book.id)
        do {
            try await store.syncOnce(id: book.id)
            XCTFail("Cached shared diaries must not sync before consent")
        } catch DiaryServiceError.notConfigured {}
        let before = await http.requests
        XCTAssertTrue(before.isEmpty)
        let client = try XCTUnwrap(store.accountService)
        let account = try await client.deletionAccount(expectedUID: book.sharing?.userID)
        try await store.deleteAccount(account, verification: nil)
        XCTAssertTrue(store.archive.books.isEmpty)
        XCTAssertNil(store.consentReceipt)
        let requests = await http.requests
        XCTAssertEqual(requests.map { $0.url?.lastPathComponent }, ["token", "deleteDiaryAccount"])
    }

    @MainActor
    func testRestoredBooksDoNotStartAnonymousSessionsBeforeAppleRecovery() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let original = snapshot()
        let archive = DiaryArchive(books: [try cached(original)])
        try disk.save(archive)
        let credentials = TestCredentials()
        let http = ScriptedDiaryHTTP([appleReply(), invite])
        let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
        let store = DiaryStore(disk: disk, service: service)
        let token = String(repeating: "a", count: 43)
        let operations: [@MainActor () async throws -> Void] = [
            { try await store.syncOnce(id: original.id) },
            { _ = try await store.createShared(title: "New", date: .now, name: "Alex") },
            { _ = try await store.previewShared(token: token) },
            { _ = try await store.joinShared(token: token, name: "Alex") },
            { try await store.openShared(id: original.id) },
            { _ = try await store.inviteShared(id: original.id) }
        ]
        for operation in operations {
            do {
                try await operation()
                XCTFail("Sharing must wait for the original account")
            } catch {
                XCTAssertEqual(error as? DiaryServiceError, .authentication)
            }
        }
        let requests = await http.requests
        XCTAssertTrue(requests.isEmpty, "Do not create a replacement account or consume a one-use invitation")
        let saved = try await credentials.load()
        XCTAssertNil(saved)
        XCTAssertEqual(try disk.load(), archive)

        try await store.connectApple(proof, mode: .recover(uid: original.owner))
        let ticket = try await store.inviteShared(id: original.id)
        XCTAssertEqual(ticket.token, "one-use")
    }

    @MainActor
    func testAnotherSessionCannotConsumeAnInviteForARestoredArchive() async throws {
        let disk = DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.url) }
        let archive = DiaryArchive(books: [try cached(snapshot(owner: "original"))])
        try disk.save(archive)
        let other = snapshot()
        let joined = (200, String(decoding: try JSONEncoder().encode(other), as: UTF8.self))
        for cachedSession in [false, true] {
            let credentials = TestCredentials("previous-token")
            let http = ScriptedDiaryHTTP([refresh, joined])
            let service = FirebaseDiaryService(backend: backend, credentials: credentials, http: http)
            if cachedSession { _ = try await service.userID() }
            let store = DiaryStore(disk: disk, service: service)
            do {
                _ = try await store.joinShared(token: String(repeating: "a", count: 43), name: "Alex")
                XCTFail("A different UID must not be allowed to join")
            } catch DiaryServiceError.authentication {}
            let requests = await http.requests
            XCTAssertEqual(requests.map { $0.url?.host }, ["securetoken.googleapis.com"])
            let saved = try await credentials.load()
            XCTAssertEqual(saved, cachedSession ? "rotated" : "previous-token")
            XCTAssertEqual(try disk.load(), archive)
        }
    }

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
