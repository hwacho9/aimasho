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

    func exchange(_ proof: AppleProof, mode: AppleLoginMode, linking: DiaryIdentity?,
                  http: any DiaryHTTP) async throws -> (DiaryIdentity, AppleSession) {
        guard supportsApple, var parts = URLComponents(url: signup, resolvingAgainstBaseURL: false) else {
            throw DiaryServiceError.notConfigured
        }
        parts.path = "/v1/accounts:signInWithIdp"
        guard let url = parts.url, !proof.user.isEmpty, !proof.identityToken.isEmpty, !proof.nonce.isEmpty,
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
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, status) = try await http.send(request)
        if status == 429 { throw DiaryServiceError.limit }
        if status >= 500 { throw DiaryServiceError.unavailable }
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
