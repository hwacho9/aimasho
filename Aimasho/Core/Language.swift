import Foundation

extension UserDefaults {
    static let diaryPreferences: UserDefaults = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestDiary") ||
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
            ProcessInfo.processInfo.arguments.first?.contains("xctest") == true ||
            NSClassFromString("XCTestCase") != nil,
           let suite = UserDefaults(suiteName: "app.aimasho.tests.\(UUID().uuidString)") {
            return suite
        }
        #endif
        return .standard
    }()
}

enum Language: String, CaseIterable, Codable {
    case ko, ja

    static var system: Language {
        Locale.preferredLanguages.first?.hasPrefix("ja") == true ? .ja : .ko
    }

    var locale: Locale { Locale(identifier: self == .ja ? "ja_JP" : "ko_KR") }

    func callAsFunction(_ korean: String, _ japanese: String) -> String {
        self == .ko ? korean : japanese
    }

    func name(_ person: Int) -> String {
        guard person >= 0 else { return "–" }
        if person > 0, let nickname = CompanionDirectory.nickname(person) { return nickname }
        guard person <= 3 else { return self("친구 \(person)", "友だち \(person)") }
        return self == .ko ? ["나", "유이", "린", "하나"][person] : ["自分", "ゆい", "りん", "はな"][person]
    }
}

enum CompanionDirectory {
    private static let preferences = UserDefaults.diaryPreferences
    private static let extraIDsKey = "diary.additionalPeople"
    private static let revisionKey = "diary.contactsRevision"
    static let nameLimit = 12

    static var ids: [Int] {
        let extra = preferences.array(forKey: extraIDsKey) as? [Int] ?? []
        return [1, 2, 3] + Set(extra.filter { $0 > 3 }).sorted()
    }

    static func nickname(_ id: Int) -> String? {
        guard let value = preferences.string(forKey: "diary.person.\(id)"),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matching(_ name: String, lang: Language) -> Int? {
        let clean = normalized(name)
        guard !clean.isEmpty else { return nil }
        let alternate: Language = lang == .ko ? .ja : .ko
        return ([0] + ids).first { id in
            normalized(lang.name(id)).localizedCaseInsensitiveCompare(clean) == .orderedSame ||
            normalized(alternate.name(id)).localizedCaseInsensitiveCompare(clean) == .orderedSame
        }
    }

    @discardableResult
    static func add(_ name: String, lang: Language) -> Int? {
        let clean = normalized(name)
        guard !clean.isEmpty, clean.count <= nameLimit else { return nil }
        if let existing = matching(clean, lang: lang) { return existing == 0 ? nil : existing }
        var extra = Array(ids.dropFirst(3))
        let id = (extra.last ?? 3) + 1
        extra.append(id)
        preferences.set(clean, forKey: "diary.person.\(id)")
        preferences.set(extra, forKey: extraIDsKey)
        preferences.set(preferences.integer(forKey: revisionKey) + 1, forKey: revisionKey)
        return id
    }

    @discardableResult
    static func rename(_ id: Int, to name: String, lang: Language) -> Bool {
        let clean = normalized(name)
        guard ids.contains(id), !clean.isEmpty, clean.count <= nameLimit else { return false }
        if let existing = matching(clean, lang: lang), existing != id { return false }
        if clean == lang.name(id) { return true }
        preferences.set(clean, forKey: "diary.person.\(id)")
        preferences.set(preferences.integer(forKey: revisionKey) + 1, forKey: revisionKey)
        return true
    }
}
