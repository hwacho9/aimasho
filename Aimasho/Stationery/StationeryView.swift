import SwiftUI

struct StationeryView: View {
    let lang: Language
    let book: DiaryBook
    let apply: (PaperStyle) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: PaperStyle?

    private var style: PaperStyle { selection ?? book.paperStyle }
    private var cover: DiaryPhoto? { book.picks.first ?? book.photos.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    preview
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: 12)], spacing: 12) {
                        ForEach(PaperStyle.allCases, id: \.self) { paper in
                            swatch(paper)
                        }
                    }
                    Text(lang("이 일기의 모든 페이지에 적용돼요.", "この日記の全ページに反映されます。",
                              "This changes the paper on every page of this diary."))
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: 410)
                .padding(18)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    DiaryAnalytics.shared.action(.stationeryApply)
                    apply(style)
                } label: {
                    Text(lang("이 종이로 꾸미기", "この紙にする", "Use this paper")).frame(maxWidth: 380)
                }
                .buttonStyle(ActionPill(tint: style.binding))
                .accessibilityIdentifier("stationery.apply")
                .padding(.horizontal, 18).padding(.vertical, 10)
                .frame(maxWidth: .infinity).background(.regularMaterial)
            }
            .background(Theme.paper)
            .foregroundStyle(Theme.ink)
            .navigationTitle(lang("일기장 꾸미기", "日記の着せ替え", "Choose paper"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("취소", "キャンセル", "Cancel")) {
                        DiaryAnalytics.shared.action(.stationeryCancel)
                        dismiss()
                    }
                }
            }
        }
        .diarySheet()
        .diaryScreen(.stationery)
    }

    private var preview: some View {
        VStack(spacing: 14) {
            Text(book.title)
                .font(.system(.headline, design: .rounded, weight: .heavy))
                .lineLimit(1).foregroundStyle(style.binding)
            ZStack {
                if let cover, let image = PhotoFiles.preview(cover.source) {
                    image.resizable().scaledToFit()
                        .frame(width: 150, height: 104)
                        .padding(6).padding(.bottom, 16).background(.white)
                        .overlay(alignment: .bottomLeading) {
                            Text(cover.time).font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.muted).padding(.leading, 7).padding(.bottom, 3)
                        }
                        .shadow(color: .black.opacity(0.16), radius: 3, y: 2)
                        .rotationEffect(.degrees(-4))
                } else {
                    StickerImage(kind: "camera").frame(width: 90, height: 126)
                }
                Rectangle().fill(style.tapeA.opacity(0.72))
                    .frame(width: 68, height: 16).rotationEffect(.degrees(-13)).offset(x: -42, y: -58)
                Rectangle().fill(style.tapeB.opacity(0.72))
                    .frame(width: 57, height: 16).rotationEffect(.degrees(-24)).offset(x: 57, y: 49)
            }
        }
        .padding(.leading, 10).padding(.vertical, 22)
        .frame(maxWidth: 288)
        .background(PaperSurface(style: style))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .padding(5).padding(.bottom, 3)
        .background(style.binding, in: RoundedRectangle(cornerRadius: 9))
        .overlay { BindingRings() }
        .shadow(color: .black.opacity(0.13), radius: 6, y: 5)
        .padding(.leading, 26).padding(.trailing, 18).padding(.vertical, 19)
        .frame(maxWidth: .infinity)
        .background { ZStack { style.desk; PaperTexture() } }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityHidden(true)
    }

    private func swatch(_ paper: PaperStyle) -> some View {
        let selected = style == paper
        return Button {
            if !selected { DiaryAnalytics.shared.action(.stationerySelect) }
            selection = paper
        } label: {
            HStack(spacing: 8) {
                VStack(spacing: 0) {
                    paper.tapeA
                    paper.tapeB
                }
                .frame(width: 12, height: 32)
                .clipShape(Capsule())
                Text(paper.name(lang)).font(.subheadline.bold()).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(paper.binding.opacity(selected ? 1 : 0.35))
            }
            .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 58)
            .background(PaperSurface(style: paper))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(paper.binding.opacity(selected ? 1 : 0.25), lineWidth: selected ? 2 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(paper.name(lang))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("stationery." + paper.rawValue)
    }
}
