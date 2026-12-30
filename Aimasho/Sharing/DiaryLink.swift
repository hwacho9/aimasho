import Foundation

enum DiaryLink {
    // Link previews and hosting requests must never send the invitation credential.
    // Both the native app and the web fallback read it from the fragment.
    static let host = "aimasho-invite.web.app"
    private static let prefix = "https://\(host)/join#"

    // Only beta builds carry a TestFlight install shortcut. It never grants access
    // to the diary, and the web page only accepts the approved group's code.
    private static func isInstallCode(_ code: String) -> Bool {
        code.utf8.count == 8 && code.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
        }
    }

    static func url(token: String, testFlightCode: String? = nil) -> URL {
        let suffix = testFlightCode.flatMap { isInstallCode($0) ? "." + $0 : nil } ?? ""
        return URL(string: prefix + token + suffix)!
    }

    static func shareURL(token: String) -> URL {
        url(token: token, testFlightCode: Bundle.main.object(forInfoDictionaryKey: "AimashoTestFlightCode") as? String)
    }

    static func token(from input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let token: String
        if value.hasPrefix(prefix) {
            let parts = value.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 1 || (parts.count == 2 && isInstallCode(String(parts[1]))) else { return nil }
            token = String(parts[0])
        } else if value.contains(":") {
            // Older invitations and the web page's explicit Open button.
            guard let link = URLComponents(string: value),
                  link.scheme?.lowercased() == "aimasho", link.host?.lowercased() == "join",
                  link.user == nil, link.password == nil, link.port == nil, link.fragment == nil,
                  link.path.isEmpty, let items = link.queryItems, items.count == 1,
                  items[0].name == "token", let raw = items[0].value else { return nil }
            token = raw
        } else { token = value }
        let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8
        guard token.utf8.count == 43, token.utf8.allSatisfy(alphabet.contains) else { return nil }
        return token
    }
}

extension Error {
    func diaryMessage(_ lang: Language) -> String {
        switch self as? DiaryServiceError {
        case .notConfigured:
            return lang("지금은 초대할 수 없어요. 일기는 계속 쓸 수 있어요.",
                        "今は招待できません。日記は引き続き書けます。",
                        "Invitations are unavailable. You can still write in your diary.")
        case .authentication:
            #if os(iOS)
            return lang("설정 → 내 계정에서 기존 계정을 확인해 주세요.", "設定 → アカウントで元のアカウントを確認してください。",
                        "Check your original account in Settings → Account.")
            #else
            return lang("이 기기에서 참여 정보를 확인할 수 없어요.", "この端末では参加情報を確認できません。", "We couldn’t verify your membership on this device.")
            #endif
        case .forbidden:
            return lang("이 기기에서 참여 정보를 확인할 수 없어요.", "この端末では参加情報を確認できません。", "We couldn’t verify your membership on this device.")
        case .sharedAccount:
            return lang("다른 서비스와 함께 쓰는 계정이라 삭제를 중단했어요. TestFlight 피드백이나 테스트 초대자를 통해 문의해 주세요.",
                        "ほかのサービスと共用のアカウントのため削除を中止しました。TestFlightのフィードバックまたはテストの招待者にご連絡ください。",
                        "Deletion stopped because another service uses this account. Contact us through TestFlight feedback or your test inviter.")
        case .blocked:
            return lang("차단 설정으로 이 일기를 열 수 없어요.", "ブロック設定により、この日記を開けません。", "This diary is hidden by your block settings.")
        case .albumDeleted:
            return lang("이미 삭제된 앨범이에요.", "このアルバムは削除されました。", "This album has been deleted.")
        case .invalidInvite:
            return lang("더 이상 유효하지 않은 초대예요. 친구에게 다시 초대해 달라고 해 주세요.",
                        "この招待は無効です。友だちにもう一度招待してもらってください。",
                        "This invitation is no longer valid. Ask your friend for a new one.")
        case .conflict:
            return lang("친구의 변경 사항을 받아온 뒤 다시 시도해 주세요.", "友だちの変更を読み込んでからもう一度お試しください。",
                        "Sync your friends’ changes and try again.")
        case .limit:
            return lang("인원이나 사진, 편집 횟수 한도에 도달했어요.", "人数、写真、編集回数のいずれかが上限に達しました。",
                        "This diary has reached its limit for members, photos, or edits.")
        case .invalidRequest:
            return lang("입력 내용이나 사진 크기를 확인해 주세요.", "入力内容や写真のサイズを確認してください。", "Check your entries and the photo size.")
        default:
            return lang("연결할 수 없어요. 잠시 후 다시 시도해 주세요.", "接続できません。しばらくしてからお試しください。", "Couldn’t connect. Try again in a moment.")
        }
    }
}
