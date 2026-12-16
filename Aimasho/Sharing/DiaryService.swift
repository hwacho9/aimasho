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
        if let signingIn { return try await signingIn.value }
        if let session, session.token != rejected, session.expires.timeIntervalSinceNow > 60 { return session }
        let task = Task { [backend, credentials, http, session] in
            try await backend.signIn(credentials: credentials, http: http, expectedUID: session?.uid)
        }
        signingIn = task
        defer { signingIn = nil }
        let fresh = try await task.value
        session = fresh
        return fresh
    }

    func userID() async throws -> String { try await identity().uid }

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
        while true {
            let token = try await identity(rejected: rejected).token
            try Task.checkCancellation()
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, status) = try await http.send(request)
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
