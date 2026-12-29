import SwiftUI

enum DiaryLegalDocument: String, CaseIterable, Identifiable {
    var id: String { rawValue }
    case terms, privacy, collection

    func title(_ lang: Language) -> String {
        switch self {
        case .terms: lang("이용약관", "利用規約", "Terms of Use")
        case .privacy: lang("개인정보 처리방침", "プライバシーポリシー", "Privacy Policy")
        case .collection: lang("개인정보 수집·이용", "個人情報の取得・利用", "Data collection and use")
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
        Section(lang("약관 및 정책", "規約とポリシー", "Terms and policies")) {
            ForEach([DiaryLegalDocument.terms, .privacy], id: \.self) { document in
                NavigationLink {
                    DiaryLegalReader(document: document, lang: lang)
                } label: {
                    Label {
                        Text(document.title(lang)).foregroundStyle(Theme.ink)
                    } icon: {
                        Image(systemName: document == .terms ? "doc.text" : "lock.doc")
                            .foregroundStyle(Theme.teal)
                    }
                }
                .accessibilityIdentifier(document == .terms ? "settings.terms" : "settings.privacyPolicy")
            }
        }
    }
}

struct DiaryLegalReader: View {
    let document: DiaryLegalDocument
    let lang: Language

    var body: some View {
        let articles = document.articles(lang)
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let introduction = articles.first {
                        VStack(alignment: .leading, spacing: 12) {
                            DiaryHeading(introduction.heading)
                            Text(verbatim: introduction.body).lineSpacing(4)
                        }
                        .id(introduction.heading)
                        Divider()
                        ForEach(articles.dropFirst(), id: \.heading) { article in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(verbatim: article.heading)
                                    .font(.headline).foregroundStyle(Theme.teal)
                                    .accessibilityAddTraits(.isHeader)
                                Text(verbatim: article.body).lineSpacing(4)
                            }
                            .id(article.heading)
                        }
                        if document == .privacy, let url = URL(string: "https://firebase.google.com/support/privacy") {
                            Link(destination: url) {
                                Label(lang("Firebase 개인정보 보호 및 보안", "Firebase のプライバシーとセキュリティ",
                                           "Privacy and security in Firebase"), systemImage: "arrow.up.right.square")
                                    .font(.subheadline.bold()).foregroundStyle(Theme.teal)
                                    .frame(minHeight: 44)
                            }
                        }
                    } else {
                        Label(lang("문서를 열지 못했어요.", "文書を開けませんでした。", "Couldn’t open this document."),
                              systemImage: "exclamationmark.triangle")
                    }
                }
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
                .frame(maxWidth: 640, alignment: .leading)
                .padding(22)
            }
            .accessibilityIdentifier("legal.\(document.rawValue)")
            .toolbar {
                if articles.count > 1 {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            ForEach(articles, id: \.heading) { article in
                                Button(article.heading) { scroll.scrollTo(article.heading, anchor: .top) }
                            }
                        } label: {
                            Label(lang("목차", "目次", "Contents"), systemImage: "list.bullet")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("legal.contents")
                    }
                }
            }
        }
        .background(Theme.paper)
        .navigationTitle(document.title(lang))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
