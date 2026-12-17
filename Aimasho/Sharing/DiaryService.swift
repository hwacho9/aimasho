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
}

struct SharedMember: Codable, Equatable, Sendable {
    var uid: String
    var name: String
}

struct SharedPhoto: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var minute: Int
    var uid: String
}

struct SharedScene: Codable, Equatable, Sendable {
    var hour: Int
    var title: String
    var notes: [SharedNote]
    var stickers: [DiarySticker]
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

enum DiaryServiceError: Error, Equatable, Sendable {
    case notConfigured, authentication, forbidden, invalidInvite, conflict
    case limit, invalidRequest, unavailable, invalidResponse
}

protocol DiaryService: Sendable {
    func userID() async throws -> String
    func create(id: UUID, title: String, date: Int, dayZone: String, name: String) async throws -> SharedSnapshot
    func invite(id: UUID) async throws -> DiaryInvite
    func preview(token: String) async throws -> DiaryPreview
    func join(token: String, name: String) async throws -> SharedSnapshot
    func read(id: UUID, revision: Int?) async throws -> SharedSnapshot
    func image(id: UUID, photoID: UUID) async throws -> Data
    func add(id: UUID, photoID: UUID, minute: Int, jpeg: Data) async throws -> SharedSnapshot
    func remove(id: UUID, photoID: UUID) async throws -> SharedSnapshot
    func retime(id: UUID, photoID: UUID, minute: Int) async throws -> SharedSnapshot
    func edit(id: UUID, revision: Int, scene: SharedScene) async throws -> SharedSnapshot
}

actor FirebaseDiaryService: DiaryService {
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

    #if DEBUG
    static func forTestingEmulator() -> FirebaseDiaryService {
        actor MemoryCredentials: DiaryCredentials {
            var refresh: String?
            func load() -> String? { refresh }
            func save(_ token: String) { refresh = token }
            func remove() { refresh = nil }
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
    private func identity(rejected: String? = nil) async throws -> DiaryIdentity {
        try Task.checkCancellation()
        guard !changingAccount else { throw AppleLoginError.busy }
        let started = generation
        if let signingIn {
            let fresh = try await signingIn.value
            guard !changingAccount, generation == started else { throw DiaryServiceError.authentication }
            return fresh
        }
        if let session, session.token != rejected, session.expires.timeIntervalSinceNow > 60 { return session }
        let task = Task { [backend, credentials, http, session] in
            try await backend.signIn(credentials: credentials, http: http, expectedUID: session?.uid)
        }
        signingIn = task
        defer { signingIn = nil }
        let fresh = try await task.value
        guard !changingAccount, generation == started else { throw DiaryServiceError.authentication }
        session = fresh
        return fresh
    }

    func userID() async throws -> String { try await identity().uid }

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
        var token: String?
        var revision: Int?
        var photoID: UUID?
        var minute: Int?
        var jpeg: Data?
        var scene: SharedScene?
    }

    private func send<Response: Decodable>(_ body: Request) async throws -> Response {
        var request = URLRequest(url: backend.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        var rejected: String?
        let started = generation
        while true {
            let auth = try await identity(rejected: rejected)
            guard started == generation else { throw DiaryServiceError.authentication }
            let token = auth.token
            try Task.checkCancellation()
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, status) = try await http.send(request)
            guard started == generation else { throw DiaryServiceError.authentication }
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
            case 410: throw DiaryServiceError.invalidInvite
            case 413, 429: throw DiaryServiceError.limit
            default: throw DiaryServiceError.unavailable
            }
        }
    }

    func create(id: UUID, title: String, date: Int, dayZone: String, name: String) async throws -> SharedSnapshot {
        try await send(Request(action: "create", id: id, title: title, date: date, dayZone: dayZone, name: name))
    }

    func invite(id: UUID) async throws -> DiaryInvite {
        try await send(Request(action: "invite", id: id))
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

    func add(id: UUID, photoID: UUID, minute: Int, jpeg: Data) async throws -> SharedSnapshot {
        try await send(Request(action: "add", id: id, photoID: photoID, minute: minute, jpeg: jpeg))
    }

    func remove(id: UUID, photoID: UUID) async throws -> SharedSnapshot {
        try await send(Request(action: "remove", id: id, photoID: photoID))
    }

    func retime(id: UUID, photoID: UUID, minute: Int) async throws -> SharedSnapshot {
        try await send(Request(action: "retime", id: id, photoID: photoID, minute: minute))
    }

    func edit(id: UUID, revision: Int, scene: SharedScene) async throws -> SharedSnapshot {
        try await send(Request(action: "edit", id: id, revision: revision, scene: scene))
    }
}
