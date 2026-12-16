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
