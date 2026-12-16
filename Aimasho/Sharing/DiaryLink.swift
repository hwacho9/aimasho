import Foundation

enum DiaryLink {
    static func url(token: String) -> URL {
        var link = URLComponents()
        link.scheme = "aimasho"
        link.host = "join"
        link.queryItems = [URLQueryItem(name: "token", value: token)]
        return link.url!
    }

    static func token(from input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let token: String
        if value.contains(":") {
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
            return lang("공유 서버 설정이 필요해요. 개인 일기는 계속 쓸 수 있어요.",
                        "共有サーバーの設定が必要です。個人の日記は引き続き使えます。")
        case .authentication, .forbidden:
            return lang("이 기기에서 참여 정보를 확인할 수 없어요.", "この端末では参加情報を確認できません。")
        case .invalidInvite:
            return lang("이미 썼거나 만료된 초대예요. 새 링크를 요청해 주세요.",
                        "使用済みか期限切れの招待です。新しいリンクをもらってください。")
        case .conflict:
            return lang("친구의 변경 사항을 받아온 뒤 다시 시도해 주세요.", "友だちの変更を読み込んでからもう一度お試しください。")
        case .limit:
            return lang("인원이나 사진, 편집 횟수 한도에 도달했어요.", "人数、写真、編集回数のいずれかが上限に達しました。")
        case .invalidRequest:
            return lang("입력 내용이나 사진 크기를 확인해 주세요.", "入力内容や写真のサイズを確認してください。")
        default:
            return lang("연결할 수 없어요. 잠시 후 다시 시도해 주세요.", "接続できません。しばらくしてからお試しください。")
        }
    }
}
