import Foundation

/// The signed-in user's index contains only shared book IDs. It never grants membership.
/// Always open a result through sharedDiary, which checks the current Firebase UID.
struct DiaryDirectory: Sendable {
    let http: any DiaryHTTP

    private static let root = "projects/aimasho/databases/(default)/documents"
    private static let origin = "https://firestore.googleapis.com/v1/"
    private static let field = "diaryBookIDs"
    private static let maxIDs = 1_024

    func merge(ids: Set<UUID>, as identity: DiaryIdentity) async throws -> Set<UUID> {
        guard identity.uid.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil,
              !identity.token.isEmpty, identity.token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              identity.expires > Date() else { throw DiaryServiceError.authentication }
        guard ids.count <= Self.maxIDs else { throw DiaryServiceError.limit }

        let name = "\(Self.root)/users/\(identity.uid)"
        if !ids.isEmpty {
            try await append(ids, to: name, token: identity.token)
        }
        let url = URL(string: "\(Self.origin)\(name)?mask.fieldPaths=\(Self.field)")!
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        guard let data = try await send(request, token: identity.token, allowMissing: ids.isEmpty) else { return [] }
        guard let record = try? JSONDecoder().decode(Record.self, from: data), record.name == name else {
            throw DiaryServiceError.invalidResponse
        }
        let values = record.fields?.diaryBookIDs?.arrayValue.values ?? []
        guard values.count <= Self.maxIDs else { throw DiaryServiceError.limit }
        let result = try Set(values.map { item -> UUID in
            guard let id = UUID(uuidString: item.stringValue) else { throw DiaryServiceError.invalidResponse }
            return id
        })
        guard ids.isSubset(of: result) else { throw DiaryServiceError.invalidResponse }
        return result
    }

    private struct Record: Decodable {
        let name: String
        let fields: Fields?
        struct Fields: Decodable { let diaryBookIDs: Field? }
        struct Field: Decodable { let arrayValue: ArrayValue }
        struct ArrayValue: Decodable { let values: [Value]? }
        struct Value: Decodable { let stringValue: String }
    }

    private func append(_ ids: Set<UUID>, to name: String, token: String) async throws {
        // An empty update mask preserves every existing profile field. The transform
        // also works for a new profile and merges concurrent additions on other devices.
        let values = ids.map(\.uuidString).sorted().map { ["stringValue": $0] }
        let transform: [String: Any] = [
            "fieldPath": Self.field,
            "appendMissingElements": ["values": values]
        ]
        let write: [String: Any] = [
            "update": ["name": name],
            "updateMask": ["fieldPaths": [String]()],
            "updateTransforms": [transform]
        ]
        let url = URL(string: "\(Self.origin)\(Self.root):commit")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["writes": [write]])
        guard let data = try await send(request, token: token),
              let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = response["writeResults"] as? [[String: Any]], results.count == 1 else {
            throw DiaryServiceError.invalidResponse
        }
    }

    private func send(_ request: URLRequest, token: String, allowMissing: Bool = false) async throws -> Data? {
        try Task.checkCancellation()
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, status) = try await http.send(request)
        switch status {
        case 200:
            guard data.count <= 256 * 1_024 else { throw DiaryServiceError.limit }
            return data
        case 400: throw DiaryServiceError.invalidRequest
        case 401: throw DiaryServiceError.authentication
        case 403: throw DiaryServiceError.forbidden
        case 404 where allowMissing: return nil
        case 404: throw DiaryServiceError.invalidResponse
        case 413, 429: throw DiaryServiceError.limit
        default: throw DiaryServiceError.unavailable
        }
    }
}
