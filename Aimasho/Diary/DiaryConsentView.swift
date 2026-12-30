import SwiftUI

struct DiaryConsentView: View {
    let lang: Language
    let purpose: DiaryConsentPurpose
    let onAccept: () -> Void
    let onCancel: () -> Void

    @ObservedObject private var analytics = DiaryAnalytics.shared
    @State private var terms = false
    @State private var collection = false
    @State private var usage = false

    private var all: Binding<Bool> {
        Binding(get: { terms && collection && (!analytics.needsDecision || usage) }, set: { value in
            terms = value
            collection = value
            if analytics.needsDecision { usage = value }
        })
    }

    private var introduction: String {
        switch purpose {
        case .apple:
            lang("Apple로 로그인하면 공동 일기를 다른 기기에서도 불러올 수 있어요. 개인 일기는 이 기기에만 저장돼요.",
                 "Appleでサインインすると、ほかの端末でも共同日記を復元できます。個人の日記はこの端末にだけ保存されます。",
                 "Sign in with Apple to restore shared diaries on other devices. Private diaries stay on this device.")
        case .sharing:
            lang("일기를 공유하거나 초대를 미리 보면 익명 게스트 계정이 만들어질 수 있어요. 미리보기만으로 일기에 참여되지는 않아요.",
                 "共有や招待のプレビューで匿名のゲストアカウントが作成される場合があります。プレビューだけで日記に参加することはありません。",
                 "Sharing or previewing an invitation may create an anonymous guest account. You can preview an invitation without joining the diary.")
        case .renewal:
            lang("계정과 공동 일기를 계속 사용하려면 필수 항목에 동의해 주세요. 동의하지 않아도 이 기기의 개인 일기는 사용할 수 있어요.",
                 "アカウントと共同日記の利用を続けるには、必須項目に同意してください。同意しなくても端末の個人の日記は使えます。",
                 "Review the required items to keep using your account and shared diaries. You can still use private diaries on this device if you decline.")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        DiaryHeading(lang("계속하기 전에 확인해 주세요", "続ける前にご確認ください", "Before you continue"))
                        Text(introduction)
                            .font(.subheadline).foregroundStyle(Theme.muted).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    choices
                    privacyLink
                }
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 510, alignment: .leading)
                .padding(22)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    if analytics.needsDecision { analytics.setEnabled(usage) }
                    onAccept()
                } label: {
                    Text(lang("동의하고 계속하기", "同意して続ける", "Agree and continue"))
                        .font(.system(.body, design: .rounded).weight(.bold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionPill(tint: Theme.teal))
                .disabled(!terms || !collection)
                .accessibilityIdentifier("consent.continue")
                .frame(maxWidth: 510).padding(.horizontal, 22).padding(.vertical, 12)
                .background(Theme.paper)
            }
            .background(Theme.paper)
            .navigationTitle(lang("약관 및 동의", "規約と同意", "Terms and consent"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("취소", "キャンセル", "Cancel"), action: onCancel)
                        .accessibilityIdentifier("consent.cancel")
                }
            }
        }
        .tint(Theme.teal)
        .diarySheet()
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 0) {
            check(lang("전체 동의", "すべてに同意", "Agree to all"), value: all, id: "consent.all")
                .padding(.vertical, 5)
            Divider()
            required(.terms, value: $terms, readID: "consent.readTerms")
            Divider()
            required(.collection, value: $collection, readID: "consent.readCollection")
            #if os(iOS)
            if analytics.needsDecision {
                Divider()
                check(lang("앱 사용 분석", "利用状況の分析", "App analytics"),
                      value: $usage, id: "consent.analytics", kind: lang("선택", "任意", "Optional"))
                    .padding(.vertical, 8)
                Text(lang.analyticsExplanation + " " +
                     lang("거절해도 모든 기능을 쓸 수 있어요.", "許可しなくてもすべての機能を使えます。",
                          "All features work if you decline."))
                    .font(.footnote).foregroundStyle(Theme.muted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
            }
            #endif
        }
        .padding(.horizontal, 16)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
    }

    private func required(_ document: DiaryLegalDocument, value: Binding<Bool>, readID: String) -> some View {
        let title = document.title(lang)
        return HStack(spacing: 4) {
            check(title, value: value, id: "consent.\(document.rawValue)", kind: lang("필수", "必須", "Required"))
            NavigationLink {
                DiaryLegalReader(document: document, lang: lang)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.subheadline.bold()).foregroundStyle(Theme.teal)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(lang("\(title) 보기", "\(title)を読む", "Read \(title)"))
            .accessibilityIdentifier(readID)
        }
        .padding(.vertical, 10)
    }

    private func check(_ title: String, value: Binding<Bool>, id: String, kind: String? = nil) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            HStack(spacing: 12) {
                Image(systemName: value.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(value.wrappedValue ? Theme.teal : Theme.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if let kind {
                        Text(kind).font(.caption.bold()).foregroundStyle(Theme.teal)
                    }
                    Text(title).font(kind == nil ? .headline : .body.weight(.medium))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([kind, title].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(value.wrappedValue ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private var privacyLink: some View {
        NavigationLink {
            DiaryLegalReader(document: .privacy, lang: lang)
        } label: {
            HStack {
                Label(DiaryLegalDocument.privacy.title(lang), systemImage: "lock.doc")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
            }
            .font(.subheadline.bold()).foregroundStyle(Theme.teal)
            .padding(.horizontal, 16).padding(.vertical, 6)
            .frame(minHeight: 48)
            .background(Theme.linen, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("consent.privacy")
    }
}
