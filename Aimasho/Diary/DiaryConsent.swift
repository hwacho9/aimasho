import Foundation

enum DiaryConsentPurpose { case apple, sharing, renewal }

// Only bump these versions for changes that require a new decision.
// The privacy policy is a notice, not an additional blanket consent.
struct DiaryConsentReceipt: Codable, Equatable {
    static let terms = "1.0"
    static let collection = "1.0"
    static let key = "diary.serviceConsent.v1"

    let termsVersion: String
    let collectionVersion: String
    let acceptedAt: Date
    var appleUID: String?

    init(termsVersion: String = terms, collectionVersion: String = collection,
         acceptedAt: Date = .now, appleUID: String?) {
        self.termsVersion = termsVersion
        self.collectionVersion = collectionVersion
        self.acceptedAt = acceptedAt
        self.appleUID = appleUID
    }

    func isCurrent(for uid: String?) -> Bool {
        termsVersion == Self.terms && collectionVersion == Self.collection && appleUID == uid
    }

    static func load(from preferences: UserDefaults) -> Self? {
        guard let data = preferences.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(Self.self, from: data)
    }

    func save(in preferences: UserDefaults) {
        preferences.set(try? PropertyListEncoder().encode(self), forKey: Self.key)
    }
}
