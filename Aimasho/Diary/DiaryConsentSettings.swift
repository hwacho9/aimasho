import SwiftUI

struct DiaryConsentSettings: View {
    @ObservedObject var store: DiaryStore
    let lang: Language
    @ObservedObject private var analytics = DiaryAnalytics.shared
    @State private var reviewing = false

    private var title: String { lang("동의 내역", "同意の履歴", "Consent details") }

    var body: some View {
        NavigationLink {
            Form {
                Section {
                    if let receipt = store.consentReceipt, receipt.appleUID == store.appleAccount?.uid {
                        LabeledContent(lang("동의 일시", "同意日時", "Agreed on")) {
                            Text(receipt.acceptedAt, format: .dateTime.year().month().day().hour().minute())
                        }
                        .accessibilityIdentifier("consent.acceptedAt")
                        LabeledContent(DiaryLegalDocument.terms.title(lang), value: "v" + receipt.termsVersion)
                            .accessibilityIdentifier("consent.version")
                        LabeledContent(DiaryLegalDocument.collection.title(lang), value: "v" + receipt.collectionVersion)
                    } else {
                        Text(lang("이 기기에서 동의한 내역이 없어요.", "この端末には同意の記録がありません。",
                                  "There’s no record of consent on this device."))
                            .foregroundStyle(Theme.muted)
                    }
                    if store.requiresConsent {
                        Button(lang("약관 확인하기", "規約を確認", "Review terms")) { reviewing = true }
                            .accessibilityIdentifier("consent.review")
                    }
                } header: {
                    Text(lang("이 기기의 최근 동의", "この端末での最新の同意", "Latest consent on this device"))
                }
                #if os(iOS)
                if analytics.isAvailable {
                    Section(lang("선택 사항", "任意", "Optional")) {
                        DiaryPrivacyButton(lang: lang, showStatus: true)
                    }
                }
                #endif
                Section(lang("현재 문서", "現在の文書", "Current documents")) {
                    ForEach(DiaryLegalDocument.allCases, id: \.self) { document in
                        NavigationLink(document.title(lang)) { DiaryLegalReader(document: document, lang: lang) }
                    }
                }
            }
            .diarySettingsForm()
            .navigationTitle(title)
            .sheet(isPresented: $reviewing) {
                DiaryConsentView(lang: lang, purpose: .renewal, onAccept: {
                    store.acceptConsent()
                    reviewing = false
                }, onCancel: { reviewing = false })
            }
        } label: {
            Label(title, systemImage: "checkmark.seal")
        }
        .accessibilityIdentifier("settings.consent")
    }
}
