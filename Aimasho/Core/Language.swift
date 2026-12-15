import Foundation

extension UserDefaults {
    static let diaryPreferences: UserDefaults = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestDiary"),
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
        guard (0...3).contains(person) else { return "–" }
        if person != 0, let nickname = UserDefaults.diaryPreferences.string(forKey: "diary.person.\(person)"),
           !nickname.isEmpty {
            return nickname
        }
        return self == .ko ? ["나", "유이", "린", "하나"][person] : ["自分", "ゆい", "りん", "はな"][person]
    }
}
