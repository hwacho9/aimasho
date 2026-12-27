import Foundation

extension UserDefaults {
    static let diaryPreferences: UserDefaults = {
        #if DEBUG
        let runID = ProcessInfo.processInfo.environment["AIMASHO_WELCOME_TEST_ID"]
            .flatMap(UUID.init(uuidString:)) ?? UUID()
        if ProcessInfo.processInfo.arguments.contains("-uiTestDiary") ||
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
            ProcessInfo.processInfo.arguments.first?.contains("xctest") == true ||
            NSClassFromString("XCTestCase") != nil,
           let suite = UserDefaults(suiteName: "app.aimasho.tests.\(runID.uuidString)") {
            return suite
        }
        #endif
        return .standard
    }()
}

enum Language: String, CaseIterable, Codable {
    case ko, ja, en

    static var system: Language {
        preferred(in: Locale.preferredLanguages)
    }

    static func preferred(in identifiers: [String]) -> Language {
        for identifier in identifiers {
            let code = Locale.Language(identifier: identifier).languageCode?.identifier
            if let code, let language = Language(rawValue: code) { return language }
        }
        return .ko
    }

    var displayName: String {
        switch self {
        case .ko: return "한국어"
        case .ja: return "日本語"
        case .en: return "English"
        }
    }

    var locale: Locale {
        switch self {
        case .ko: return Locale(identifier: "ko_KR")
        case .ja: return Locale(identifier: "ja_JP")
        case .en: return Locale(identifier: "en_US")
        }
    }

    func callAsFunction(_ korean: String, _ japanese: String, _ english: String) -> String {
        switch self {
        case .ko: return korean
        case .ja: return japanese
        case .en: return english
        }
    }

    var diarySettingsTitle: String { self("다이어리 설정", "日記の設定", "Diary settings") }

    /// English count phrases, including irregular plurals such as "diaries".
    func count(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        let noun = n == 1 ? singular : (plural ?? singular + "s")
        return "\(n) \(noun)"
    }

    func name(_ person: Int) -> String {
        guard person >= 0 else { return "–" }
        if person == 0 { return self("나", "自分", "Me") }
        return CompanionDirectory.nickname(person) ?? self("작성자", "投稿者", "Author")
    }
}

enum CompanionDirectory {
    private static let preferences = UserDefaults.diaryPreferences
    private static let extraIDsKey = "diary.additionalPeople"
    private static let revisionKey = "diary.contactsRevision"
    static let nameLimit = 12

    static func nickname(_ id: Int) -> String? {
        // The old diary.person.* keys include user-entered aliases and sample slots.
        guard let value = preferences.string(forKey: "diary.joinedPerson.\(id)"),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Old private diaries store integer photo credits. Keep those IDs reserved, even
    // if the owner has signed out. They never establish a shared membership.
    static var reservedIDs: Set<Int> {
        Set(preferences.array(forKey: extraIDsKey) as? [Int] ?? [])
    }

    static func remember(_ friends: [Int: String]) {
        let previous = reservedIDs
        var ids = previous
        var changed = false
        for (id, name) in friends where id > 3 {
            ids.insert(id)
            if nickname(id) != name {
                preferences.set(name, forKey: "diary.joinedPerson.\(id)")
                changed = true
            }
        }
        if ids != previous { preferences.set(ids.sorted(), forKey: extraIDsKey) }
        if changed { preferences.set(preferences.integer(forKey: revisionKey) + 1, forKey: revisionKey) }
    }
}
