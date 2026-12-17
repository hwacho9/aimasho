import Foundation
import Security

protocol DiaryHTTP: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

final class DiaryURLSession: NSObject, DiaryHTTP, URLSessionTaskDelegate {
    private let session = URLSession(configuration: .ephemeral)

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let response = response as? HTTPURLResponse else { throw DiaryServiceError.invalidResponse }
        return (data, response.statusCode)
    }

    // Never forward a refresh token, invite or photo to a redirect destination.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

protocol DiaryCredentials: Sendable {
    func load() async throws -> String?
    func save(_ token: String) async throws
    func remove() async throws
}

struct DiaryKeychain: DiaryCredentials {
    let account: String

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "\(Bundle.main.bundleIdentifier ?? "app.aimasho.diary").firebase.refresh",
         kSecAttrAccount: account,
         kSecUseDataProtectionKeychain: true]
    }

    func load() throws -> String? {
        var lookup = query
        lookup[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw DiaryServiceError.authentication
        }
        return token
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DiaryServiceError.authentication
        }
    }

    func save(_ token: String) throws {
        let values = [kSecValueData: Data(token.utf8)]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = values[kSecValueData]
            item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw DiaryServiceError.authentication }
    }
}

struct DiaryIdentity: Sendable {
    let uid: String
    let token: String
    let expires: Date
}

struct DiaryBackend: Sendable {
    let endpoint: URL
    let signup: URL
    private let refresh: URL

    // The app determines all hosts, including the emulator. No invite can select a backend.
    static func configured() -> DiaryBackend? {
        #if DEBUG
        if let host = ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] {
            return host == "127.0.0.1" ? .emulator : nil
        }
        #endif
        if let key = Bundle.main.object(forInfoDictionaryKey: "AimashoFirebaseAPIKey") as? String,
           let backend = production(apiKey: key) { return backend }
        guard let url = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["PROJECT_ID"] as? String == "aimasho", let key = plist["API_KEY"] as? String else { return nil }
        return production(apiKey: key)
    }

    static func production(apiKey: String) -> DiaryBackend? {
        guard apiKey.wholeMatch(of: #/[A-Za-z0-9_-]{16,128}/#) != nil,
              let signup = URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=\(apiKey)"),
              let refresh = URL(string: "https://securetoken.googleapis.com/v1/token?key=\(apiKey)") else { return nil }
        return DiaryBackend(endpoint: URL(string: "https://asia-northeast1-aimasho.cloudfunctions.net/sharedDiary")!,
                            signup: signup, refresh: refresh)
    }

    #if DEBUG
    static let emulator = DiaryBackend(
        endpoint: URL(string: "http://127.0.0.1:5001/demo-aimasho-e2e/asia-northeast1/sharedDiary")!,
        signup: URL(string: "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-test-key")!,
        refresh: URL(string: "http://127.0.0.1:9099/securetoken.googleapis.com/v1/token?key=demo-test-key")!
    )
    #endif

    func signIn(credentials: any DiaryCredentials, http: any DiaryHTTP, expectedUID: String?) async throws -> DiaryIdentity {
        let stored = try await credentials.load()
        var apple = try AppleSession.read(stored)
        if let apple, apple.refresh == nil { throw DiaryServiceError.authentication }
        let saved = apple?.refresh ?? stored
        var request = URLRequest(url: saved == nil ? signup : refresh, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        if let saved {
            guard let escaped = saved.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
                throw DiaryServiceError.authentication
            }
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("grant_type=refresh_token&refresh_token=\(escaped)".utf8)
        } else {
            // A refresh failure must never silently replace the user who owns these books.
            guard expectedUID == nil else { throw DiaryServiceError.authentication }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"returnSecureToken":true}"#.utf8)
        }
        let (data, status) = try await http.send(request)
        if status == 429 { throw DiaryServiceError.limit }
        if status >= 500 { throw DiaryServiceError.unavailable }
        struct Response: Decodable {
            let idToken: String
            let refreshToken: String
            let expiresIn: String
            let localId: String?
            let userId: String?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard status == 200, let response = try? decoder.decode(Response.self, from: data),
              let uid = response.localId ?? response.userId, !uid.isEmpty, expectedUID == nil || uid == expectedUID,
              apple == nil || uid == apple?.uid,
              !response.idToken.isEmpty, !response.refreshToken.isEmpty,
              let ttl = TimeInterval(response.expiresIn), ttl.isFinite, ttl > 0 else {
            throw DiaryServiceError.authentication
        }
        if saved != response.refreshToken {
            apple?.refresh = response.refreshToken
            try await credentials.save(apple?.encoded() ?? response.refreshToken)
        }
        return DiaryIdentity(uid: uid, token: response.idToken, expires: Date().addingTimeInterval(ttl))
    }
}
