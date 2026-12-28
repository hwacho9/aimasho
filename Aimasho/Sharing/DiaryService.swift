import Foundation

struct SharedSnapshot: Codable, Equatable, Sendable {
    var id: UUID
    var title: String
    var date: Int
    var dayZone: String
    var owner: String
    var revision: Int
    var members: [SharedMember]
    var photos: [SharedPhoto]
    var scenes: [SharedScene]
    var place: String?
}

struct SharedMember: Codable, Equatable, Sendable {
    var uid: String
    var name: String
}

/// Only app artwork or an in-memory thumbnail can be a profile icon.
struct DiaryAvatar: Codable, Equatable, Sendable {
    static let presets = (0...3).map { "avatar-\($0)" } + DiarySticker.kinds.map { "sticker-\($0)" }

    let preset: String?
    let jpeg: Data?

    init(preset: String) {
        self.preset = preset
        self.jpeg = nil
    }

    init(jpeg: Data) {
        self.preset = nil
        self.jpeg = jpeg
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if fields.contains(.preset), !fields.contains(.jpeg) {
            self.init(preset: try fields.decode(String.self, forKey: .preset))
        } else if fields.contains(.jpeg), !fields.contains(.preset) {
            self.init(jpeg: try fields.decode(Data.self, forKey: .jpeg))
        } else {
            throw DiaryServiceError.invalidResponse
        }
        guard isValid else { throw DiaryServiceError.invalidResponse }
    }

    var isValid: Bool {
        if let preset { return jpeg == nil && Self.presets.contains(preset) }
        guard let jpeg else { return false }
        return PhotoFiles.isAvatarJPEG(jpeg)
    }
}

struct SharedPhoto: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var minute: Int
    var uid: String
    var place: String?
    var dayOffset: Int?

    var hourKey: Int { DiaryTimeline.hour(dayOffset: dayOffset, minute: minute) }
}

struct SharedScene: Codable, Equatable, Sendable {
    var hour: Int
    var title: String
    var notes: [SharedNote]
    var stickers: [DiarySticker]
    var photoOrder: [UUID]?
    var pagePlaces: [Int: String]?
    var dayOffset: Int?

    var hourKey: Int { DiaryTimeline.hour(dayOffset: dayOffset, minute: hour * 60) }
}

struct SharedNote: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var uid: String
    var body: String
    var x: Double?
    var y: Double?
    var page: Int?
}

struct DiaryPreview: Codable, Equatable, Sendable {
    var id: UUID
    var title: String
    var memberCount: Int
    var joined: Bool
    var redeemed: Bool
    var expiresAt: Int
}

struct DiaryInvite: Codable, Equatable, Sendable {
    var token: String
    var expiresAt: Int
}

struct DiaryRecipient: Codable, Equatable, Sendable {
    let uid: String
    let sourceID: UUID
}

struct DiaryInvitation: Decodable, Equatable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let sender: String
    let expiresAt: Int
}

struct DiaryActivityItem: Identifiable, Equatable, Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case inviteReceived, inviteSent, accepted, declined, joined, photo, note, sticker, both
    }

    let id: String
    let diaryID: UUID
    let kind: Kind
    let createdAt: Int
    let title: String
    let person: String
    var personUID: String?
    var hour: Int?
    var page: Int?
    var expiresAt: Int?
    var photoID: UUID?
    var photoCount: Int?
    var dayOffset: Int?

    var hourKey: Int? { hour.map { DiaryTimeline.hour(dayOffset: dayOffset, minute: $0 * 60) } }
}

protocol DiaryActivityService: DiaryService {
    func activity(uid: String) async throws -> [DiaryActivityItem]
}

protocol DiaryInvitationService: DiaryService {
    func create(id: UUID, title: String, date: Int, dayZone: String, name: String,
                friends: [DiaryRecipient], uid: String, place: String?) async throws -> SharedSnapshot
    func inviteFriends(id: UUID, uid: String, friends: [DiaryRecipient]) async throws -> [String]
    func pending(id: UUID, uid: String) async throws -> [String]
    func inbox(uid: String) async throws -> [DiaryInvitation]
    func accept(id: UUID, name: String, uid: String) async throws -> SharedSnapshot
    func decline(id: UUID, uid: String) async throws
}

enum DiaryServiceError: Error, Equatable, Sendable {
    case notConfigured, authentication, forbidden, invalidInvite, conflict, albumDeleted, blocked, sharedAccount
    case limit, invalidRequest, unavailable, invalidResponse
}

protocol DiaryService: Sendable {
    func userID(expectedUID: String?) async throws -> String
    func create(id: UUID, title: String, date: Int, dayZone: String, name: String,
                place: String?) async throws -> SharedSnapshot
    func invite(id: UUID) async throws -> DiaryInvite
    func preview(token: String) async throws -> DiaryPreview
    func join(token: String, name: String) async throws -> SharedSnapshot
    func read(id: UUID, revision: Int?) async throws -> SharedSnapshot
    func image(id: UUID, photoID: UUID) async throws -> Data
    func add(id: UUID, photoID: UUID, minute: Int, jpeg: Data, place: String?, dayOffset: Int?) async throws -> SharedSnapshot
    func remove(id: UUID, photoID: UUID) async throws -> SharedSnapshot
    func retime(id: UUID, photoID: UUID, minute: Int, place: String?, dayOffset: Int?) async throws -> SharedSnapshot
    func edit(id: UUID, revision: Int, scene: SharedScene) async throws -> SharedSnapshot
}

protocol DiaryAvatarService: DiaryService {
    func avatar(uid: String) async throws -> DiaryAvatar?
    func setAvatar(_ avatar: DiaryAvatar?, uid: String) async throws
    func avatars(id: UUID, uid: String) async throws -> [String: DiaryAvatar]
}

protocol DiaryAlbumService: DiaryService {
    func updateAlbum(id: UUID, revision: Int, title: String, date: Int, dayZone: String, uid: String,
                     place: String?) async throws -> SharedSnapshot
    func deleteAlbum(id: UUID, revision: Int, uid: String) async throws
}

actor FirebaseDiaryService: DiaryAvatarService, DiaryAlbumService {
    private let backend: DiaryBackend
    private let credentials: any DiaryCredentials
    private let http: any DiaryHTTP
    private var session: DiaryIdentity?
    private var generation: UInt64 = 0
    private var changingAccount = false
    private var signingIn: Task<DiaryIdentity, Error>?

    private static let live: FirebaseDiaryService? = {
        guard let backend = DiaryBackend.configured() else { return nil }
        return FirebaseDiaryService(backend: backend,
                                    credentials: DiaryKeychain(account: backend.endpoint.absoluteString),
                                    http: DiaryURLSession())
    }()

    static func configured() -> FirebaseDiaryService? { live }

    // A reset sends an explicit null. A missing field must never clear a cached icon.
    private struct AvatarValue: Codable {
        let icon: DiaryAvatar?
        init(_ icon: DiaryAvatar?) { self.icon = icon }
        init(from decoder: Decoder) throws { icon = try Optional<DiaryAvatar>(from: decoder) }
        func encode(to encoder: Encoder) throws { try icon.encode(to: encoder) }
    }

    #if DEBUG
    private actor MemoryCredentials: DiaryCredentials {
        var refresh: String?
        init(_ refresh: String? = nil) { self.refresh = refresh }
        func load() -> String? { refresh }
        func save(_ token: String) { refresh = token }
        func remove() { refresh = nil }
    }

    static func forTestingProfile() -> FirebaseDiaryService {
        actor ProfileHTTP: DiaryHTTP {
            var user = ["localId": "profile-test"]

            func send(_ request: URLRequest) throws -> (Data, Int) {
                switch request.url?.path {
                case "/v1/token":
                    let token = ["user_id": "profile-test", "id_token": "test-id",
                                 "refresh_token": "test-refresh", "expires_in": "3600"]
                    return (try JSONEncoder().encode(token), 200)
                case "/v1/accounts:lookup":
                    return (try JSONEncoder().encode(["users": [user]]), 200)
                case "/v1/accounts:update":
                    struct Update: Decodable { let displayName: String }
                    user["displayName"] = try JSONDecoder().decode(Update.self, from: request.httpBody ?? Data()).displayName
                    return (try JSONEncoder().encode(user), 200)
                case "/v1/projects/aimasho/databases/(default)/documents/users/profile-test":
                    return (Data(), 404) // No shared books yet.
                case "/sharedDiary":
                    struct Command: Decodable { let action: String }
                    let data = request.httpBody ?? Data()
                    let preferences = UserDefaults.diaryPreferences
                    let key = "uiTest.server.avatar"
                    switch try JSONDecoder().decode(Command.self, from: data).action {
                    case "avatar": break
                    case "setAvatar":
                        struct Update: Decodable { let avatar: AvatarValue }
                        let icon = try JSONDecoder().decode(Update.self, from: data).avatar.icon
                        preferences.set(try icon.map { try JSONEncoder().encode($0) }, forKey: key)
                    default: throw URLError(.unsupportedURL)
                    }
                    let icon = try preferences.data(forKey: key).map { try JSONDecoder().decode(DiaryAvatar.self, from: $0) }
                    return (try JSONEncoder().encode(["avatar": AvatarValue(icon)]), 200)
                default: throw URLError(.unsupportedURL)
                }
            }
        }
        let account = AppleSession(uid: "profile-test", user: "apple-profile-test", refresh: "test-refresh")
        return FirebaseDiaryService(backend: .production(apiKey: "offline-profile-test")!,
                                    credentials: MemoryCredentials(try? account.encoded()), http: ProfileHTTP())
    }

    static func forTestingEmulator(offlineWelcome: Bool = false) -> FirebaseDiaryService {
        if offlineWelcome {
            struct Offline: DiaryHTTP {
                func send(_ request: URLRequest) async throws -> (Data, Int) {
                    throw URLError(.notConnectedToInternet)
                }
            }
            return FirebaseDiaryService(backend: .production(apiKey: "offline-welcome-test")!,
                                        credentials: MemoryCredentials(), http: Offline())
        }
        return FirebaseDiaryService(backend: .emulator, credentials: MemoryCredentials(), http: DiaryURLSession())
    }
    #endif

    init(backend: DiaryBackend, credentials: any DiaryCredentials, http: any DiaryHTTP) {
        self.backend = backend
        self.credentials = credentials
        self.http = http
    }

    // Concurrent reads, uploads and invite requests must reuse a single anonymous identity.
    private func identity(rejected: String? = nil, expectedUID: String? = nil) async throws -> DiaryIdentity {
        try Task.checkCancellation()
        guard !changingAccount else { throw AppleLoginError.busy }
        if let expectedUID, let session, session.uid != expectedUID { throw DiaryServiceError.authentication }
        let started = generation
        if let signingIn {
            let fresh = try await signingIn.value
            guard !changingAccount, generation == started else { throw DiaryServiceError.authentication }
            return fresh
        }
        if let session, session.token != rejected, session.expires.timeIntervalSinceNow > 60 { return session }
        let task = Task { [backend, credentials, http, session] in
            try await backend.signIn(credentials: credentials, http: http, expectedUID: session?.uid ?? expectedUID)
        }
        signingIn = task
        defer { signingIn = nil }
        let fresh = try await task.value
        guard !changingAccount, generation == started else { throw DiaryServiceError.authentication }
        session = fresh
        return fresh
    }

    func userID(expectedUID: String? = nil) async throws -> String {
        let uid = try await identity(expectedUID: expectedUID).uid
        // A concurrent caller may have started authentication without an archive.
        guard expectedUID == nil || expectedUID == uid else { throw DiaryServiceError.authentication }
        return uid
    }

    nonisolated var supportsApple: Bool { backend.supportsApple }

    func appleAccount() async throws -> AppleAccount? {
        try AppleSession.read(await credentials.load())?.account
    }

    // No refresh or guest sign-up can finish over an Apple credential exchange.
    func authenticateApple(_ credential: AppleProof, mode: AppleLoginMode) async throws -> String {
        guard !changingAccount, signingIn == nil else { throw AppleLoginError.busy }
        changingAccount = true
        defer { changingAccount = false }
        let stored = try await credentials.load()
        let apple = try AppleSession.read(stored)
        var linking: DiaryIdentity?
        switch mode {
        case .signIn:
            guard apple == nil else { throw AppleLoginError.conflict }
        case .link(let uid):
            guard apple == nil, stored != nil else { throw AppleLoginError.conflict }
            if let session, session.expires.timeIntervalSinceNow > 60 {
                linking = session
            } else {
                linking = try await backend.signIn(credentials: credentials, http: http, expectedUID: uid)
            }
        case .recover(let uid):
            if let apple, apple.uid != uid || apple.user != credential.user { throw AppleLoginError.conflict }
        }
        let (newIdentity, record) = try await backend.exchange(credential, mode: mode, linking: linking, http: http)
        try await credentials.save(record.encoded())
        generation &+= 1
        session = newIdentity
        return newIdentity.uid
    }

    func invalidateApple(user: String) async throws {
        guard !changingAccount else { throw AppleLoginError.busy }
        changingAccount = true
        defer { changingAccount = false }
        // A token rotation already in progress must finish before removing its credential.
        if let signingIn { _ = await signingIn.result }
        guard var record = try AppleSession.read(await credentials.load()), record.user == user else { return }
        generation &+= 1
        session = nil
        record.refresh = nil
        try await credentials.save(record.encoded())
    }

    func signOutApple(uid: String) async throws {
        guard !changingAccount, signingIn == nil else { throw AppleLoginError.busy }
        changingAccount = true
        defer { changingAccount = false }
        guard try AppleSession.read(await credentials.load())?.uid == uid else { throw AppleLoginError.conflict }
        try await credentials.remove()
        generation &+= 1
        session = nil
    }

    // Looking at Settings must never create an anonymous Firebase account.
    func deletionReceipt() async throws -> DiaryDeletionReceipt? {
        guard !changingAccount, signingIn == nil else { throw AppleLoginError.busy }
        changingAccount = true
        defer { changingAccount = false }
        guard let receipt = try DiaryDeletionReceipt.read(await credentials.load()) else { return nil }
        if receipt.pending != nil { return try await sendDeletion(receipt) }
        return receipt
    }

    func hasSavedAccount() async throws -> Bool {
        try await credentials.load() != nil
    }

    func deletionAccount(expectedUID: String?) async throws -> DiaryDeletionAccount {
        guard !changingAccount, let saved = try await credentials.load() else {
            throw DiaryServiceError.authentication
        }
        if let apple = try AppleSession.read(saved) {
            guard expectedUID == nil || expectedUID == apple.uid else { throw AppleLoginError.conflict }
            return DiaryDeletionAccount(uid: apple.uid, appleUser: apple.user)
        }
        let uid = try await userID(expectedUID: expectedUID)
        return DiaryDeletionAccount(uid: uid, appleUser: nil)
    }

    func deleteAccount(_ account: DiaryDeletionAccount, verification: DiaryAppleVerification?) async throws -> DiaryDeletionReceipt {
        guard !changingAccount, signingIn == nil else { throw AppleLoginError.busy }
        changingAccount = true
        defer { changingAccount = false }
        guard let saved = try await credentials.load() else { throw DiaryServiceError.authentication }
        let auth: DiaryIdentity
        var manualRevocation = false
        if let apple = try AppleSession.read(saved) {
            // A new Apple proof is required. Never create a new UID on the removal path.
            guard let verification, apple.uid == account.uid, apple.user == account.appleUser,
                  verification.proof.user == apple.user else { throw AppleLoginError.conflict }
            let (fresh, _) = try await backend.exchange(verification.proof, mode: .recover(uid: apple.uid),
                                                        linking: nil, http: http)
            auth = fresh
            // Do not revoke the Apple grant for a login shared by the legacy meetup app.
            let request = deletionRequest(token: auth.token, checking: true)
            let (data, status) = try await http.send(request)
            if status == 409 { throw DiaryServiceError.sharedAccount }
            struct Check: Decodable { let allowed: Bool }
            guard status == 200, (try? JSONDecoder().decode(Check.self, from: data))?.allowed == true else {
                throw DiaryServiceError.unavailable
            }
            // Apple TN3194 requires completing deletion even if revocation isn't available.
            do { try await backend.revokeApple(code: verification.code, identity: fresh, http: http) }
            catch { manualRevocation = true }
        } else {
            guard account.appleUser == nil, verification == nil else { throw AppleLoginError.conflict }
            if let session, session.expires.timeIntervalSinceNow > 60 {
                auth = session
            } else {
                auth = try await backend.signIn(credentials: credentials, http: http, expectedUID: account.uid)
            }
        }
        guard auth.uid == account.uid else { throw AppleLoginError.conflict }
        // A lost reply can leave no Firebase account to sign into. Save the exact
        // request in the device-only Keychain before the destructive call.
        guard let current = try await credentials.load() else { throw DiaryServiceError.authentication }
        let pending = DiaryDeletionReceipt(uid: auth.uid, manualRevocation: manualRevocation,
                                           pending: .init(token: auth.token, previous: current))
        try await credentials.save(pending.encoded())
        generation &+= 1
        session = nil
        return try await sendDeletion(pending)
    }

    private func deletionRequest(token: String, checking: Bool) -> URLRequest {
        let endpoint = backend.endpoint.deletingLastPathComponent().appendingPathComponent("deleteDiaryAccount")
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 550)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = checking ? Data(#"{"action":"checkDeletion"}"#.utf8) : Data(#"{"action":"deleteAccount"}"#.utf8)
        return request
    }

    private func sendDeletion(_ saved: DiaryDeletionReceipt) async throws -> DiaryDeletionReceipt {
        guard let pending = saved.pending else { return saved }
        let request = deletionRequest(token: pending.token, checking: false)
        struct Reply: Decodable { let deleted: Bool }
        // A response may be lost after Firebase Authentication has already been deleted.
        // Replay only the original authenticated request, never refresh into another user.
        for attempt in 0...1 {
            let response: (Data, Int)
            do { response = try await http.send(request) }
            catch let error as URLError where attempt == 0 && [.timedOut, .networkConnectionLost].contains(error.code) {
                continue
            }
            let (data, status) = response
            if (400..<500).contains(status) {
                // A rejected request needs a fresh login or operator assistance.
                try await credentials.save(pending.previous)
                if status == 409 { throw DiaryServiceError.sharedAccount }
                throw DiaryServiceError.authentication
            }
            if status >= 500 && attempt == 0 { continue }
            guard status == 200 else { throw DiaryServiceError.unavailable }
            guard (try? JSONDecoder().decode(Reply.self, from: data))?.deleted == true else {
                throw DiaryServiceError.invalidResponse
            }
            let receipt = DiaryDeletionReceipt(uid: saved.uid, manualRevocation: saved.manualRevocation)
            try await credentials.save(receipt.encoded())
            return receipt
        }
        throw DiaryServiceError.unavailable
    }

    func forgetDeletedAccount(_ receipt: DiaryDeletionReceipt) async throws {
        guard !changingAccount, signingIn == nil else { throw AppleLoginError.busy }
        changingAccount = true
        defer { changingAccount = false }
        guard receipt.pending == nil, try DiaryDeletionReceipt.read(await credentials.load()) == receipt else { throw AppleLoginError.conflict }
        try await credentials.remove()
        generation &+= 1
        session = nil
    }

    func profileName(uid: String) async throws -> String? {
        try await profile(uid: uid, setting: nil)
    }

    func updateProfileName(_ name: String, uid: String) async throws {
        guard DiaryProfile.validName(name) == name else { throw DiaryServiceError.invalidRequest }
        _ = try await profile(uid: uid, setting: name)
    }

    private func profile(uid: String, setting name: String?) async throws -> String? {
        let started = generation
        guard supportsApple, !changingAccount, let account = try await appleAccount(),
              !account.needsLogin, account.uid == uid else { throw DiaryServiceError.authentication }
        var rejected: String?
        while true {
            guard !changingAccount, started == generation else { throw DiaryServiceError.authentication }
            let auth = try await identity(rejected: rejected, expectedUID: uid)
            guard !changingAccount, started == generation, auth.uid == uid else { throw DiaryServiceError.authentication }
            let result: String?
            do {
                result = try await backend.profile(as: auth, setting: name, http: http)
            } catch DiaryServiceError.authentication where rejected == nil {
                rejected = auth.token
                continue
            }
            guard !changingAccount, started == generation else { throw DiaryServiceError.authentication }
            return result
        }
    }

    func directory(ids: Set<UUID>, uid: String) async throws -> Set<UUID> {
        guard supportsApple, let account = try await appleAccount(), !account.needsLogin, account.uid == uid else {
            throw DiaryServiceError.authentication
        }
        let auth = try await identity()
        guard auth.uid == uid else { throw AppleLoginError.conflict }
        let result = try await DiaryDirectory(http: http).merge(ids: ids, as: auth)
        guard session?.uid == uid else { throw DiaryServiceError.authentication }
        return result
    }

    // Only wire fields are encoded. Local file paths and per-device contact IDs stay on the device.
    private struct Request: Encodable {
        var action: String
        var id: UUID?
        var title: String?
        var date: Int?
        var dayZone: String?
        var name: String?
        var place: String?
        var token: String?
        var revision: Int?
        var photoID: UUID?
        var minute: Int?
        var dayOffset: Int?
        var jpeg: Data?
        var scene: SharedScene?
        var friends: [DiaryRecipient]?
        var reusable: Bool?
        var avatar: AvatarValue?
        var installation: UUID?
        var device: DiaryDevice??
    }

    private struct Failure: Decodable { let error: String }

    func send<Response: Decodable, Body: Encodable>(_ body: Body, expectedUID: String? = nil) async throws -> Response {
        var request = URLRequest(url: backend.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Diary-Multi-Day")
        request.httpBody = try JSONEncoder().encode(body)
        var rejected: String?
        let started = generation
        while true {
            let auth = try await identity(rejected: rejected, expectedUID: expectedUID)
            guard !changingAccount, started == generation, expectedUID == nil || auth.uid == expectedUID
            else { throw DiaryServiceError.authentication }
            let token = auth.token
            try Task.checkCancellation()
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, status) = try await http.send(request)
            guard !changingAccount, started == generation else { throw DiaryServiceError.authentication }
            switch status {
            case 200:
                guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
                    throw DiaryServiceError.invalidResponse
                }
                return response
            case 401 where rejected == nil: rejected = token
            case 401: throw DiaryServiceError.authentication
            case 400: throw DiaryServiceError.invalidRequest
            case 403: throw DiaryServiceError.forbidden
            case 409: throw DiaryServiceError.conflict
            case 410:
                if let failure = try? JSONDecoder().decode(Failure.self, from: data) {
                    if failure.error == "blocked" { throw DiaryServiceError.blocked }
                    if failure.error == "album-deleted" { throw DiaryServiceError.albumDeleted }
                }
                throw DiaryServiceError.invalidInvite
            case 413, 429: throw DiaryServiceError.limit
            default: throw DiaryServiceError.unavailable
            }
        }
    }

    private struct AvatarReply: Decodable { let avatar: AvatarValue }

    func setNotifications(_ device: DiaryDevice?, installation: UUID, uid: String) async throws {
        struct Reply: Decodable { let registered: Bool }
        // An explicit null removes only this installation. Other commands omit the field.
        let request = Request(action: "notifications", installation: installation, device: .some(device))
        let result: Reply = try await send(request, expectedUID: uid)
        guard result.registered == (device != nil) else { throw DiaryServiceError.invalidResponse }
    }

    func avatar(uid: String) async throws -> DiaryAvatar? {
        let result: AvatarReply = try await send(Request(action: "avatar"), expectedUID: uid)
        return result.avatar.icon
    }

    func setAvatar(_ avatar: DiaryAvatar?, uid: String) async throws {
        guard avatar?.isValid != false else { throw DiaryServiceError.invalidRequest }
        let request = Request(action: "setAvatar", avatar: AvatarValue(avatar))
        let result: AvatarReply = try await send(request, expectedUID: uid)
        guard result.avatar.icon == avatar else { throw DiaryServiceError.invalidResponse }
    }

    func avatars(id: UUID, uid: String) async throws -> [String: DiaryAvatar] {
        struct Entry: Decodable { let uid: String; let avatar: AvatarValue }
        struct Reply: Decodable { let avatars: [Entry] }
        let result: Reply = try await send(Request(action: "avatars", id: id), expectedUID: uid)
        let members = Set(result.avatars.map(\.uid))
        guard (1...8).contains(members.count), members.count == result.avatars.count,
              members.contains(uid), members.allSatisfy({ (1...128).contains($0.count) })
        else { throw DiaryServiceError.invalidResponse }
        return result.avatars.reduce(into: [:]) { $0[$1.uid] = $1.avatar.icon }
    }

    func create(id: UUID, title: String, date: Int, dayZone: String, name: String,
                place: String? = nil) async throws -> SharedSnapshot {
        try await send(Request(action: "create", id: id, title: title, date: date,
                               dayZone: dayZone, name: name, place: place))
    }

    func updateAlbum(id: UUID, revision: Int, title: String, date: Int, dayZone: String, uid: String,
                     place: String? = nil) async throws -> SharedSnapshot {
        try await send(Request(action: "updateAlbum", id: id, title: title, date: date,
                               dayZone: dayZone, place: place, revision: revision), expectedUID: uid)
    }

    func deleteAlbum(id: UUID, revision: Int, uid: String) async throws {
        struct Deletion: Decodable { let deleted: Bool; let id: UUID }
        let reply: Deletion = try await send(Request(action: "deleteAlbum", id: id, revision: revision), expectedUID: uid)
        guard reply.deleted, reply.id == id else { throw DiaryServiceError.invalidResponse }
    }

    func invite(id: UUID) async throws -> DiaryInvite {
        try await send(Request(action: "invite", id: id, reusable: true))
    }

    func preview(token: String) async throws -> DiaryPreview {
        try await send(Request(action: "preview", token: token))
    }

    func join(token: String, name: String) async throws -> SharedSnapshot {
        try await send(Request(action: "join", name: name, token: token))
    }

    func read(id: UUID, revision: Int?) async throws -> SharedSnapshot {
        try await send(Request(action: "read", id: id, revision: revision))
    }

    func image(id: UUID, photoID: UUID) async throws -> Data {
        struct ImageResponse: Decodable { let jpeg: Data }
        let result: ImageResponse = try await send(Request(action: "image", id: id, photoID: photoID))
        return result.jpeg
    }

    func add(id: UUID, photoID: UUID, minute: Int, jpeg: Data, place: String? = nil,
             dayOffset: Int? = nil) async throws -> SharedSnapshot {
        try await send(Request(action: "add", id: id, place: place, photoID: photoID, minute: minute,
                               dayOffset: dayOffset, jpeg: jpeg))
    }

    func remove(id: UUID, photoID: UUID) async throws -> SharedSnapshot {
        try await send(Request(action: "remove", id: id, photoID: photoID))
    }

    func retime(id: UUID, photoID: UUID, minute: Int, place: String? = nil,
                dayOffset: Int? = nil) async throws -> SharedSnapshot {
        try await send(Request(action: "retime", id: id, place: place, photoID: photoID, minute: minute,
                               dayOffset: dayOffset))
    }

    func edit(id: UUID, revision: Int, scene: SharedScene) async throws -> SharedSnapshot {
        try await send(Request(action: "edit", id: id, revision: revision, scene: scene))
    }
}

extension FirebaseDiaryService: DiaryActivityService {
    func activity(uid: String) async throws -> [DiaryActivityItem] {
        struct Reply: Decodable { let items: [DiaryActivityItem] }
        let result: Reply = try await send(Request(action: "activity"), expectedUID: uid)
        guard result.items.count <= 50, Set(result.items.map(\.id)).count == result.items.count, result.items.allSatisfy({
            (1...512).contains($0.id.utf8.count) && (0..<24).contains($0.hour ?? 0) &&
                DiaryTimeline.isValid(dayOffset: $0.dayOffset) && ($0.dayOffset == nil || $0.hour != nil) &&
                (0..<50).contains($0.page ?? 0) && (0...253_402_300_799).contains($0.createdAt) &&
                ($0.kind != .photo || ($0.photoID != nil && $0.personUID != nil && $0.hour != nil &&
                    (1...200).contains($0.photoCount ?? 1))) &&
                (0...253_402_300_799).contains($0.expiresAt ?? 0)
        }) else { throw DiaryServiceError.invalidResponse }
        return result.items
    }
}

extension FirebaseDiaryService: DiaryInvitationService {
    func create(id: UUID, title: String, date: Int, dayZone: String, name: String,
                friends: [DiaryRecipient], uid: String, place: String? = nil) async throws -> SharedSnapshot {
        try await send(Request(action: "create", id: id, title: title, date: date,
                               dayZone: dayZone, name: name, place: place, friends: friends), expectedUID: uid)
    }

    func inviteFriends(id: UUID, uid: String, friends: [DiaryRecipient]) async throws -> [String] {
        try await pendingRecipients(Request(action: "inviteFriends", id: id, friends: friends), uid: uid)
    }

    func pending(id: UUID, uid: String) async throws -> [String] {
        try await pendingRecipients(Request(action: "pending", id: id), uid: uid)
    }

    private func pendingRecipients(_ request: Request, uid: String) async throws -> [String] {
        struct Reply: Decodable { let recipients: [String] }
        let result: Reply = try await send(request, expectedUID: uid)
        guard result.recipients.count <= 7, Set(result.recipients).count == result.recipients.count,
              result.recipients.allSatisfy({ $0 != uid && (1...128).contains($0.count) })
        else { throw DiaryServiceError.invalidResponse }
        return result.recipients
    }

    func inbox(uid: String) async throws -> [DiaryInvitation] {
        struct Reply: Decodable { let invitations: [DiaryInvitation] }
        let result: Reply = try await send(Request(action: "inbox"), expectedUID: uid)
        return result.invitations
    }

    func accept(id: UUID, name: String, uid: String) async throws -> SharedSnapshot {
        try await send(Request(action: "accept", id: id, name: name), expectedUID: uid)
    }

    func decline(id: UUID, uid: String) async throws {
        struct Reply: Decodable { let id: UUID; let declined: Bool }
        let result: Reply = try await send(Request(action: "decline", id: id), expectedUID: uid)
        guard result.declined, result.id == id else { throw DiaryServiceError.invalidResponse }
    }
}
