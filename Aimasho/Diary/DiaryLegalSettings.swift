import SwiftUI

enum DiaryLegalDocument: String, CaseIterable {
    case terms, privacy

    func title(_ lang: Language) -> String {
        switch self {
        case .terms: lang("이용약관", "利用規約", "Terms of Use")
        case .privacy: lang("개인정보 처리방침", "プライバシーポリシー", "Privacy Policy")
        }
    }

    struct Article {
        let heading: String
        let body: String
    }

    // Bundled text follows the in-app language, including when offline.
    // Separate articles with a blank line and put the heading on its own line.
    func articles(_ lang: Language) -> [Article] {
        guard let url = Resources.url("\(rawValue).\(lang.rawValue)", "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n\n").compactMap { article in
            let parts = article.split(separator: "\n", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return Article(heading: String(parts[0]), body: String(parts[1]).trimmingCharacters(in: .newlines))
        }
    }
}

struct DiaryLegalSettings: View {
    let lang: Language

    var body: some View {
        Section {
            ForEach(DiaryLegalDocument.allCases, id: \.self) { document in
                NavigationLink {
                    reader(document)
                } label: {
                    Label(document.title(lang), systemImage: document == .terms ? "doc.text" : "hand.raised")
                }
                .accessibilityIdentifier(document == .terms ? "settings.terms" : "settings.privacyPolicy")
            }
        }
    }

    private func reader(_ document: DiaryLegalDocument) -> some View {
        let articles = document.articles(lang)
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if articles.isEmpty {
                    Text(lang("문서를 열지 못했어요.", "文書を開けませんでした。", "Couldn’t open this document."))
                }
                ForEach(articles, id: \.heading) { article in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: article.heading).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(verbatim: article.body).lineSpacing(4)
                    }
                }
                if document == .privacy, let url = URL(string: "https://firebase.google.com/support/privacy") {
                    Link(lang("Firebase 개인정보 보호 및 보안", "Firebase のプライバシーとセキュリティ", "Privacy and security in Firebase"),
                         destination: url)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 640, alignment: .leading)
            .padding()
        }
        .accessibilityIdentifier("legal.\(document.rawValue)")
        .navigationTitle(document.title(lang))
    }
}
