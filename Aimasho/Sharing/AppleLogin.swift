import Foundation

struct AppleProof: Sendable {
    let user: String
    let identityToken: String
    let nonce: String
}

enum AppleLoginMode: Equatable, Sendable {
    case signIn
    case link(uid: String)
    case recover(uid: String)
}

enum AppleLoginError: Error, Equatable {
    case conflict, disabled, busy, pendingEdits
}

struct AppleAccount: Equatable, Sendable {
    let uid: String
    let user: String
    let needsLogin: Bool
}

// Keep the provider and refresh token in a single Keychain item. Existing guest
// tokens are read verbatim. Neither Apple identity tokens nor nonces are persisted.
struct AppleSession: Codable, Sendable {
    let uid: String
    let user: String
    var refresh: String?
    var account: AppleAccount { AppleAccount(uid: uid, user: user, needsLogin: refresh == nil) }

    private static let prefix = "aimasho.apple.v1:"

    static func read(_ saved: String?) throws -> Self? {
        guard try DiaryDeletionReceipt.read(saved) == nil else { throw DiaryServiceError.authentication }
        guard let saved, saved.hasPrefix(prefix) else { return nil }
        guard let record = try? JSONDecoder().decode(Self.self, from: Data(saved.dropFirst(prefix.count).utf8)),
              !record.uid.isEmpty, !record.user.isEmpty, record.refresh?.isEmpty != true else {
            throw DiaryServiceError.authentication
        }
        return record
    }

    func encoded() throws -> String {
        Self.prefix + String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }
}

extension DiaryBackend {
    var supportsApple: Bool { endpoint.scheme == "https" && endpoint.host == "asia-northeast1-aimasho.cloudfunctions.net" }

    private func accountRequest(_ method: String, version: String = "v1", payload: [String: Any], http: any DiaryHTTP) async throws -> (Data, Int) {
        guard supportsApple, var parts = URLComponents(url: signup, resolvingAgainstBaseURL: false) else {
            throw DiaryServiceError.notConfigured
        }
        parts.path = "/\(version)/accounts:\(method)"
        guard let url = parts.url else { throw DiaryServiceError.notConfigured }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        try Task.checkCancellation()
        let (data, status) = try await http.send(request)
        if status == 429 { throw DiaryServiceError.limit }
        if status >= 500 { throw DiaryServiceError.unavailable }
        return (data, status)
    }

    // Firebase Auth's Apple revocation RPC uses Identity Platform v2. Token type
    // 3 is the single-use authorization code returned by Sign in with Apple.
    func revokeApple(code: String, identity: DiaryIdentity, http: any DiaryHTTP) async throws {
        guard !code.isEmpty else { throw DiaryServiceError.authentication }
        let (_, status) = try await accountRequest("revokeToken", version: "v2", payload: [
            "providerId": "apple.com", "tokenType": "3", "token": code, "idToken": identity.token
        ], http: http)
        guard status == 200 else { throw DiaryServiceError.authentication }
    }

    func profile(as identity: DiaryIdentity, setting name: String?, http: any DiaryHTTP) async throws -> String? {
        var payload: [String: Any] = ["idToken": identity.token]
        if let name {
            payload["displayName"] = name
            // This operation only edits the name. The existing sign-in flow owns token rotation.
            payload["returnSecureToken"] = false
        }
        let (data, status) = try await accountRequest(name == nil ? "lookup" : "update", payload: payload, http: http)
        if status == 401 { throw DiaryServiceError.authentication }
        if status == 403 { throw DiaryServiceError.forbidden }
        if status == 400 {
            let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = (body?["error"] as? [String: Any])?["message"] as? String
            if message == "INVALID_ID_TOKEN" || message == "TOKEN_EXPIRED" { throw DiaryServiceError.authentication }
            throw DiaryServiceError.invalidRequest
        }
        guard status == 200 else { throw DiaryServiceError.unavailable }
        // Never use a name from providerUserInfo as the user's chosen diary name.
        struct Profile: Decodable { let localId: String; let displayName: String? }
        struct Lookup: Decodable { let users: [Profile] }
        let decoder = JSONDecoder()
        if let name {
            guard let profile = try? decoder.decode(Profile.self, from: data),
                  profile.localId == identity.uid, profile.displayName == name else {
                throw DiaryServiceError.invalidResponse
            }
            return name
        }
        guard let result = try? decoder.decode(Lookup.self, from: data), result.users.count == 1,
              let profile = result.users.first, profile.localId == identity.uid else {
            throw DiaryServiceError.invalidResponse
        }
        return profile.displayName
    }

    func exchange(_ proof: AppleProof, mode: AppleLoginMode, linking: DiaryIdentity?,
                  http: any DiaryHTTP) async throws -> (DiaryIdentity, AppleSession) {
        guard !proof.user.isEmpty, !proof.identityToken.isEmpty, !proof.nonce.isEmpty,
              let jwt = proof.identityToken.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let nonce = proof.nonce.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw DiaryServiceError.authentication
        }
        var payload: [String: Any] = [
            "postBody": "providerId=apple.com&id_token=\(jwt)&nonce=\(nonce)",
            "requestUri": "http://localhost",
            "returnSecureToken": true
        ]
        let expected: String?
        switch mode {
        case .signIn: expected = nil
        case .link(let uid):
            guard let linking, linking.uid == uid else { throw AppleLoginError.conflict }
            expected = uid
            payload["idToken"] = linking.token
        case .recover(let uid):
            expected = uid
            payload["autoCreate"] = false
        }
        let (data, status) = try await accountRequest("signInWithIdp", payload: payload, http: http)
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DiaryServiceError.invalidResponse
        }
        let message = (body["error"] as? [String: Any])?["message"] as? String ?? body["errorMessage"] as? String
        if body["needConfirmation"] as? Bool == true ||
            ["FEDERATED_USER_ID_ALREADY_LINKED", "EMAIL_EXISTS", "ACCOUNT_EXISTS_WITH_DIFFERENT_CREDENTIAL",
             "USER_NOT_FOUND"].contains(where: { message?.hasPrefix($0) == true }) {
            throw AppleLoginError.conflict
        }
        if message?.hasPrefix("OPERATION_NOT_ALLOWED") == true || message?.hasPrefix("CONFIGURATION_NOT_FOUND") == true {
            throw AppleLoginError.disabled
        }
        guard status == 200, message == nil, body["providerId"] as? String == "apple.com",
              let uid = body["localId"] as? String, !uid.isEmpty,
              let token = body["idToken"] as? String, !token.isEmpty,
              let refresh = body["refreshToken"] as? String, !refresh.isEmpty,
              let expiry = body["expiresIn"] as? String, let ttl = TimeInterval(expiry),
              ttl.isFinite, ttl > 0 else { throw DiaryServiceError.authentication }
        guard expected == nil || expected == uid else { throw AppleLoginError.conflict }
        return (DiaryIdentity(uid: uid, token: token, expires: Date().addingTimeInterval(ttl)),
                AppleSession(uid: uid, user: proof.user, refresh: refresh))
    }
}
