import XCTest
#if os(iOS)
import UserNotifications
#endif
@testable import Aimasho

private struct ActivityCredentials: DiaryCredentials {
    func load() -> String? { "refresh" }
    func save(_ token: String) {}
    func remove() {}
}

private actor ActivityHTTP: DiaryHTTP {
    var replies: [String]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [String]) { self.replies = replies }

    func send(_ request: URLRequest) throws -> (Data, Int) {
        if request.url?.path == "/v1/token" {
            let response = #"{"id_token":"test","user_id":"me","refresh_token":"refresh","expires_in":"3600"}"#
            return (Data(response.utf8), 200)
        }
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.badServerResponse) }
        return (Data(replies.removeFirst().utf8), 200)
    }
}

final class DiaryNotificationTests: XCTestCase {
    func testPhotoActivityIdentifiesTheContributorAndDiary() async throws {
        let diary = UUID(), photo = UUID()
        let response = #"{"items":[{"id":"upload","diaryID":"\#(diary)","kind":"photo","createdAt":345,"title":"Weekend","person":"Kai","personUID":"friend","hour":13,"photoID":"\#(photo)","photoCount":6}]}"#
        let http = ActivityHTTP([response])
        let backend = try XCTUnwrap(DiaryBackend.production(apiKey: "test-only-api-key"))
        let client = FirebaseDiaryService(backend: backend, credentials: ActivityCredentials(), http: http)
        let result = try await client.activity(uid: "me")
        let item = try XCTUnwrap(result.first)
        XCTAssertEqual(item.diaryID, diary)
        for lang in Language.allCases {
            XCTAssertTrue(item.message(lang).contains("Kai"))
            XCTAssertTrue(item.message(lang).contains("Weekend"))
            XCTAssertTrue(item.message(lang).contains("6"))
        }
    }

    func testActivityRequestUsesTheCurrentAccountAndChecksDiaryRoutes() async throws {
        let id = UUID()
        let note = #"{"id":"event","diaryID":"\#(id)","kind":"both","createdAt":345,"title":"Day","person":"Ren","personUID":"friend","hour":23,"page":49}"#
        let invite = #"{"id":"request","diaryID":"\#(id)","kind":"inviteSent","createdAt":123,"title":"Day","person":"Kai","expiresAt":86523}"#
        let invalid = note.replacingOccurrences(of: #""page":49"#, with: #""page":50"#)
        let http = ActivityHTTP([
            #"{"items":[\#(note),\#(invite)]}"#,
            #"{"items":[\#(note),\#(note)]}"#,
            #"{"items":[\#(invalid)]}"#
        ])
        let backend = try XCTUnwrap(DiaryBackend.production(apiKey: "test-only-api-key"))
        let client: any DiaryActivityService = FirebaseDiaryService(backend: backend,
                                                                     credentials: ActivityCredentials(), http: http)
        let items = try await client.activity(uid: "me")
        XCTAssertEqual(items, [
            DiaryActivityItem(id: "event", diaryID: id, kind: .both, createdAt: 345, title: "Day",
                              person: "Ren", personUID: "friend", hour: 23, page: 49),
            DiaryActivityItem(id: "request", diaryID: id, kind: .inviteSent, createdAt: 123, title: "Day",
                              person: "Kai", expiresAt: 86523)
        ])
        do {
            _ = try await client.activity(uid: "other")
            XCTFail("Changing accounts must prevent the request")
        } catch DiaryServiceError.authentication {}
        for _ in 0..<2 {
            do {
                _ = try await client.activity(uid: "me")
                XCTFail("Duplicate IDs or invalid pages must not reach the feed")
            } catch DiaryServiceError.invalidResponse {}
        }
        let requests = await http.requests
        XCTAssertEqual(requests.count, 3)
        for request in requests {
            let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
            XCTAssertEqual(body, ["action": "activity"])
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test")
        }
    }

    @MainActor
    func testActivityUsesInboxForLegacyInvitationsAndReinvites() throws {
        let suite = "test.activity.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = DiaryActivityFeed(preferences: defaults)
        let now = Int(Date().timeIntervalSince1970)
        let invite = DiaryInvitation(id: UUID(), title: "New title", sender: "Ren", expiresAt: now + 86_390)
        let expired = DiaryInvitation(id: UUID(), title: "Expired", sender: "Ren", expiresAt: now - 1)
        let note = DiaryActivityItem(id: "note", diaryID: UUID(), kind: .note, createdAt: now - 20,
                                     title: "Morning", person: "Kai", hour: 10, page: 0)
        feed.update(uid: "me", items: [note], invitations: [expired, invite])
        let legacy = try XCTUnwrap(feed.items.first)
        XCTAssertEqual(legacy.kind, .inviteReceived)
        XCTAssertEqual(legacy.createdAt, now - 10)
        XCTAssertEqual(feed.unreadCount, 2)
        feed.markRead(legacy)
        feed.update(uid: "me", items: [note], invitations: [invite])
        XCTAssertEqual(feed.items, [legacy, note])
        XCTAssertFalse(feed.isUnread(legacy))

        let event = DiaryActivityItem(id: "server", diaryID: invite.id, kind: .inviteReceived, createdAt: now - 10,
                                      title: "Old title", person: "Ren", expiresAt: invite.expiresAt)
        feed.update(uid: "me", items: [note, event], invitations: [invite])
        XCTAssertEqual(feed.items.map(\.id), ["server", "note"])
        XCTAssertEqual(feed.items.first?.title, invite.title)
        XCTAssertEqual(feed.unreadCount, 1)
        feed.update(uid: "me", items: [note, event], invitations: [])
        XCTAssertEqual(feed.items, [note])
        let renewed = DiaryInvitation(id: invite.id, title: invite.title, sender: invite.sender, expiresAt: now + 86_400)
        feed.update(uid: "me", items: [note, event], invitations: [renewed])
        XCTAssertNotEqual(feed.items.first?.id, legacy.id)
        XCTAssertNotEqual(feed.items.first?.id, event.id)
        XCTAssertEqual(feed.unreadCount, 2)
    }

    @MainActor
    func testInboxStaysActionableWhileActivityIsUnavailableAndDoesNotRestoreAnsweredInvites() async throws {
        let key = "test.activity.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let diary = UUID()
        let expiry = Int(Date.now.timeIntervalSince1970) + 60
        let pending = #"{"invitations":[{"id":"\#(diary)","sender":"Ren","title":"Park","expiresAt":\#(expiry)}]}"#
        let event = #"{"id":"old","diaryID":"\#(diary)","kind":"inviteReceived","createdAt":\#(expiry - 86400),"title":"Park","person":"Ren","expiresAt":\#(expiry)}"#
        let http = ActivityHTTP([pending, "{}", #"{"invitations":[]}"#, #"{"items":[\#(event)]}"#])
        let backend = try XCTUnwrap(DiaryBackend.production(apiKey: "test-only-api-key"))
        let client = FirebaseDiaryService(backend: backend, credentials: ActivityCredentials(), http: http)
        let store = DiaryStore(disk: DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(key)),
                               service: client)
        store.appleAccount = AppleAccount(uid: "me", user: "apple", needsLogin: false)
        let feed = DiaryActivityFeed(preferences: defaults)
        await feed.refresh(store: store)
        XCTAssertTrue(feed.failed)
        XCTAssertFalse(feed.loading)
        let invite = try XCTUnwrap(feed.items.first?.invitation)
        XCTAssertEqual(invite.id, diary)
        feed.responded(to: invite, as: "other")
        XCTAssertEqual(feed.unreadCount, 1)
        feed.responded(to: invite, as: "me")
        XCTAssertTrue(feed.items.isEmpty)
        await feed.refresh(store: store)
        XCTAssertTrue(feed.items.isEmpty)
        XCTAssertFalse(feed.failed)
    }

    @MainActor
    func testOutgoingInvitesAreVisibleUntilExpiryWithoutIncrementingTheBadge() throws {
        let feed = DiaryActivityFeed()
        let now = Int(Date.now.timeIntervalSince1970)
        let sent = DiaryActivityItem(id: "sent", diaryID: UUID(), kind: .inviteSent, createdAt: now,
                                     title: "Park", person: "Ren", expiresAt: now + 60)
        let expired = DiaryActivityItem(id: "expired", diaryID: UUID(), kind: .inviteSent, createdAt: now - 86400,
                                        title: "Beach", person: "Ren", expiresAt: now)
        feed.update(uid: "me", items: [sent, expired], invitations: [])
        XCTAssertEqual(feed.items, [sent])
        XCTAssertFalse(feed.isUnread(sent))
        XCTAssertEqual(feed.unreadCount, 0)
        let accepted = DiaryActivityItem(id: "accepted", diaryID: sent.diaryID, kind: .accepted, createdAt: now + 1,
                                         title: "Park", person: "Ren", personUID: "friend")
        feed.update(uid: "me", items: [accepted], invitations: [])
        XCTAssertTrue(feed.isUnread(accepted))
        XCTAssertEqual(feed.unreadCount, 1)
    }

    @MainActor
    func testActivityReadStateIsBoundedPrivateAndScopedToTheAccount() throws {
        let suite = "test.activity.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = DiaryActivityFeed(preferences: defaults)
        let id = UUID()
        func batch(_ start: Int) -> [DiaryActivityItem] {
            (start..<(start + 50)).map {
                DiaryActivityItem(id: "event-\($0)", diaryID: id, kind: .sticker, createdAt: $0,
                                  title: "Private title", person: "Private name", personUID: "friend")
            }
        }
        for start in stride(from: 0, to: 250, by: 50) {
            feed.update(uid: "first", items: batch(start), invitations: [])
            feed.markAllRead()
            XCTAssertEqual(feed.unreadCount, 0)
        }
        let stored = try XCTUnwrap(defaults.persistentDomain(forName: suite))
        XCTAssertEqual(stored.count, 1)
        let ids = try XCTUnwrap(stored.values.first as? [String])
        XCTAssertEqual(ids.count, 200)
        XCTAssertEqual(Set(ids), Set((50..<250).map { "event-\($0)" }))

        let last = batch(200)
        let restored = DiaryActivityFeed(preferences: defaults)
        restored.update(uid: "first", items: last, invitations: [])
        XCTAssertEqual(restored.unreadCount, 0)
        restored.update(uid: "second", items: last, invitations: [])
        XCTAssertEqual(restored.unreadCount, 50)
        restored.update(uid: nil, items: last, invitations: [])
        restored.markRead(last[0])
        XCTAssertTrue(restored.items.isEmpty)
        XCTAssertEqual(restored.unreadCount, 0)
        restored.update(uid: "second", items: last, invitations: [])
        XCTAssertTrue(restored.isUnread(last[0]))
    }

    func testDiaryAlertOpensRequestedDayWithoutConflatingTheSameHour() throws {
        let book = DiaryBook(title: "Trip", date: Date(), people: [0])
        var data: [AnyHashable: Any] = ["diaryID": book.id.uuidString, "hour": 0, "page": 0, "dayOffset": 1]
        XCTAssertEqual(try XCTUnwrap(DiaryAlertRoute(data)).position(in: book), DiaryPagePosition(hour: 24, pair: 0))
        data["dayOffset"] = -1
        XCTAssertEqual(try XCTUnwrap(DiaryAlertRoute(data)).position(in: book), DiaryPagePosition(hour: -24, pair: 0))
        data["dayOffset"] = Int.max
        XCTAssertNil(DiaryAlertRoute(data))
        data["dayOffset"] = "1"
        XCTAssertNil(DiaryAlertRoute(data))
    }

    func testFeedOpensTheDayOfTheNoteAndRejectsMalformedOffsets() async throws {
        let reply = #"{"items":[{"id":"second","diaryID":"\#(UUID())","kind":"note","createdAt":45,"title":"Trip","person":"Ren","hour":0,"dayOffset":1,"page":0}]}"#
        let http = ActivityHTTP([reply, reply.replacingOccurrences(of: #""dayOffset":1"#, with: #""dayOffset":3652059"#)])
        let backend = try XCTUnwrap(DiaryBackend.production(apiKey: "test-only-api-key"))
        let client = FirebaseDiaryService(backend: backend, credentials: ActivityCredentials(), http: http)
        let items = try await client.activity(uid: "me")
        XCTAssertEqual(items.first?.hourKey, 24)
        do {
            _ = try await client.activity(uid: "me")
            XCTFail("Out-of-range diary date")
        } catch DiaryServiceError.invalidResponse {}
    }

    func testNotificationOnlyAcceptsDiaryRoutesInBounds() {
        let id = UUID()
        var data: [AnyHashable: Any] = ["diaryID": id.uuidString, "hour": 15, "page": 2]
        XCTAssertEqual(DiaryAlertRoute(data), DiaryAlertRoute(id: id, hour: 15, page: 2))
        for (key, invalid) in [("hour", 24), ("hour", -1), ("page", -1), ("page", 50)] {
            var values = data
            values[key] = invalid
            XCTAssertNil(DiaryAlertRoute(values))
        }
        data["diaryID"] = "https://other/"
        XCTAssertNil(DiaryAlertRoute(data))
    }

    func testPhotoAlertDistinguishesDifferentPhotosAndRejectsInvalidIDs() throws {
        let id = UUID()
        var data: [AnyHashable: Any] = ["diaryID": id.uuidString, "hour": 10, "page": 0,
                                        "photoID": UUID().uuidString]
        let first = try XCTUnwrap(DiaryAlertRoute(data))
        data["photoID"] = UUID().uuidString
        XCTAssertNotEqual(first, try XCTUnwrap(DiaryAlertRoute(data)))
        data["photoID"] = "not-a-photo"
        XCTAssertNil(DiaryAlertRoute(data))
        data["photoID"] = 123
        XCTAssertNil(DiaryAlertRoute(data))
    }

    func testPhotoAlertFollowsRetimedPhotoToItsCurrentPageAndNeverOpensAReplacement() throws {
        var book = DiaryBook(title: "Trip", date: Date(), people: [0])
        let photo = DiaryPhoto(source: "beach", minute: 600, person: 0)
        book.add([photo] + (0..<4).map { DiaryPhoto(source: "beach", minute: 720 + $0, person: 0) })
        let alert = try XCTUnwrap(DiaryAlertRoute(["diaryID": book.id.uuidString, "hour": 10,
                                                   "page": 0, "photoID": photo.id.uuidString]))
        book.retime(photo.id, minute: 730)
        XCTAssertEqual(alert.position(in: book), DiaryPagePosition(hour: 12, pair: 1))
        _ = book.remove(photo.id)
        XCTAssertNil(alert.position(in: book))
    }

    func testDeviceEncodingUsesHexAndDoesNotExposeUID() throws {
        let device = DiaryDevice(token: Data([0, 15, 128, 255]), language: .ja)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(device)) as? [String: String])
        XCTAssertEqual(body["token"], "000f80ff")
        XCTAssertEqual(body["locale"], "ja")
        XCTAssertEqual(DiaryDevice(token: Data([1]), language: .en).locale, "en")
        XCTAssertEqual(Set(body.keys), ["locale", "token", "environment"])
    }

    func testGuestPreferenceAppliesWhenJoiningWithoutChangingExistingAccounts() throws {
        let suite = "test.notifications.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let choices = DiaryNotificationPreferences(defaults: defaults)
        XCTAssertTrue(choices.wantsAlerts(for: nil))
        defaults.set(false, forKey: "diary.notificationEnabled.existing")
        XCTAssertFalse(choices.wantsAlerts(for: "existing"))
        choices.set(false, for: nil)
        XCTAssertFalse(choices.wantsAlerts(for: "new"))
        choices.set(true, for: "new")
        let relaunched = DiaryNotificationPreferences(defaults: defaults)
        XCTAssertFalse(relaunched.wantsAlerts(for: nil))
        XCTAssertFalse(relaunched.wantsAlerts(for: "existing"))
        XCTAssertTrue(relaunched.wantsAlerts(for: "new"))
        XCTAssertNil(defaults.object(forKey: "diary.notificationInstallation"))
    }

    #if os(iOS)
    @MainActor
    func testStartupDoesNotPromptAndExplicitOptInNeedsNoAccount() async throws {
        let suite = "test.notifications.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DiaryStore(disk: DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(suite)), service: nil)
        var status = UNAuthorizationStatus.notDetermined
        var requests = 0
        let permission = DiaryNotifications.Permission(status: { status }, request: {
            requests += 1
            await Task.yield()
            status = .authorized
            return true
        })
        let alerts = DiaryNotifications(preferences: defaults, permission: permission)
        await alerts.refresh(store: store, lang: .en)
        XCTAssertFalse(alerts.ready)
        XCTAssertEqual(requests, 0)
        async let first: Void = alerts.prepare()
        async let foreground: Void = alerts.prepare()
        _ = await (first, foreground)
        XCTAssertTrue(alerts.ready)
        XCTAssertEqual(requests, 0)
        await alerts.refresh(store: store, lang: .en)
        XCTAssertFalse(alerts.enabled)
        XCTAssertEqual(requests, 0)
        await alerts.refresh(store: store, lang: .en, requested: true)
        XCTAssertEqual(requests, 1)
        await alerts.refresh(store: store, lang: .en)
        XCTAssertTrue(alerts.enabled)
        await alerts.refresh(store: store, lang: .en, requested: false)
        XCTAssertFalse(alerts.enabled)
        let relaunched = DiaryNotifications(preferences: defaults, permission: permission)
        await relaunched.prepare()
        await relaunched.refresh(store: store, lang: .en)
        XCTAssertFalse(relaunched.enabled)
        await relaunched.refresh(store: store, lang: .en, requested: true)
        XCTAssertTrue(relaunched.enabled)
        XCTAssertEqual(requests, 1)
        XCTAssertNil(store.avatarOwnerID)
        XCTAssertNil(defaults.object(forKey: "diary.pushRegistered"))
        XCTAssertNil(defaults.object(forKey: "diary.notificationInstallation"))
    }

    @MainActor
    func testDeniedThenReenabledInSystemSettingsWithoutAnotherPrompt() async throws {
        let suite = "test.notifications.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DiaryStore(disk: DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(suite)), service: nil)
        var status = UNAuthorizationStatus.notDetermined
        var requests = 0
        let permission = DiaryNotifications.Permission(status: { status }, request: {
            requests += 1
            status = .denied
            return false
        })
        let alerts = DiaryNotifications(preferences: defaults, permission: permission)
        await alerts.prepare()
        XCTAssertTrue(alerts.ready)
        XCTAssertFalse(alerts.denied)
        await alerts.refresh(store: store, lang: .ja, requested: true)
        XCTAssertTrue(alerts.denied)
        let relaunched = DiaryNotifications(preferences: defaults, permission: permission)
        await relaunched.prepare()
        await relaunched.refresh(store: store, lang: .ja)
        XCTAssertTrue(relaunched.denied)
        XCTAssertFalse(relaunched.enabled)
        status = .authorized
        await relaunched.refresh(store: store, lang: .ja)
        XCTAssertTrue(relaunched.enabled)
        XCTAssertFalse(relaunched.denied)
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testPermissionFailureCanRetryAndDoesNotCountAsDenial() async throws {
        let suite = "test.notifications.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DiaryStore(disk: DiaryDisk(url: FileManager.default.temporaryDirectory.appendingPathComponent(suite)), service: nil)
        var status = UNAuthorizationStatus.notDetermined
        var attempts = 0
        let alerts = DiaryNotifications(preferences: defaults, permission: .init(status: { status }, request: {
            attempts += 1
            if attempts == 1 { throw URLError(.unknown) }
            status = .authorized
            return true
        }))
        await alerts.prepare()
        await alerts.refresh(store: store, lang: .ko, requested: true)
        XCTAssertTrue(alerts.failed)
        XCTAssertFalse(alerts.denied)
        XCTAssertTrue(alerts.ready)
        await alerts.refresh(store: store, lang: .ko, requested: true)
        XCTAssertFalse(alerts.failed)
        XCTAssertTrue(alerts.enabled)
        XCTAssertEqual(attempts, 2)
    }
    #endif
}
