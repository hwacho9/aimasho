import SwiftUI

struct BookView: View {
    let lang: Language
    let book: DiaryBook
    let hour: Int
    let pair: Int
    let editing: Bool
    let action: (DiaryAction) -> Void

    private var position: Int { book.hours.firstIndex(of: hour) ?? 0 }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 820
            let width = wide ? min(510, proxy.size.width * 0.46 - 12) : min(494, max(240, proxy.size.width - 44))
            VStack(spacing: 0) {
                bar(wide: wide, compact: proxy.size.width < 380)
                ScrollView {
                    VStack(spacing: wide ? 20 : 16) {
                        if !wide { bookTitle(wide: false).frame(width: width + 4) }
                        HStack(spacing: -3) {
                            if wide { cover(width: width).frame(width: width) }
                            DiaryPage(book: book, lang: lang, hour: hour, pair: pair,
                                      width: width, editing: editing, action: action)
                        }
                        .padding(.horizontal, 12)
                        controls.frame(width: width + 6)
                    }
                    .padding(.top, wide ? 30 : 19).padding(.bottom, 25)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background { ZStack { Theme.linen; PaperTexture() }.ignoresSafeArea() }
        .foregroundStyle(Theme.ink).buttonStyle(.plain)
    }

    private func bar(wide: Bool, compact: Bool) -> some View {
        HStack(spacing: wide ? 22 : compact ? 6 : 9) {
            Button { action(.library) } label: { Brand() }.accessibilityIdentifier("brand")
            if !compact { Divider().frame(height: 21) }
            Button { action(.library) } label: {
                HStack(spacing: 6) {
                    if wide { Image(systemName: "book.closed") }
                    Text(lang("사진첩", "アルバム"))
                }.frame(minHeight: 44)
            }.accessibilityIdentifier("diary.library")
            Spacer(minLength: 1)
            Button { action(.planner) } label: {
                HStack(spacing: 4) {
                    if !compact { Image(systemName: "calendar.badge.plus") }
                    Text(lang("다음 약속", "次の予定"))
                }
                .padding(.horizontal, compact ? 8 : 11).frame(height: 35)
                .foregroundStyle(Theme.teal).background(Theme.teal.opacity(0.09), in: Capsule())
                .frame(minHeight: 44)
            }.accessibilityIdentifier("diary.planner")
            Button { action(.settings) } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 21))
                    .frame(width: 32, height: 44)
            }.accessibilityLabel(lang("언어와 친구 설정", "言語とメンバー設定")).accessibilityIdentifier("diary.settings")
        }
        .font(.system(size: wide ? 16 : 14, weight: .semibold))
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, wide ? 30 : compact ? 11 : 16)
        .frame(maxWidth: 1130, minHeight: wide ? 72 : 59)
        .frame(maxWidth: .infinity)
        .background(Theme.paper.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func bookTitle(wide: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(book.date.formatted(.verbatim("\(year: .defaultDigits).\(month: .twoDigits).\(day: .twoDigits)", locale: lang.locale, timeZone: .current, calendar: .init(identifier: .gregorian))))
                    .font(.system(size: wide ? 15 : 12, weight: .bold, design: .monospaced))
                    .tracking(0.6).foregroundStyle(Theme.binding)
                Text(book.title)
                    .font(.system(size: wide ? 32 : 25, weight: .heavy, design: .rounded))
                    .tracking(-0.9).lineLimit(2).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
            if !wide { recap }
        }
    }

    private var recap: some View {
        Button { action(.recap) } label: {
            HStack(spacing: 5) {
                Image(systemName: "star.fill").foregroundStyle(Theme.gold)
                Text(lang("리캡", "振り返り")).lineLimit(1)
            }.fixedSize()
        }.buttonStyle(ActionPill(tint: Theme.teal)).accessibilityIdentifier("diary.recap")
    }

    private func cover(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            bookTitle(wide: true)
            HStack(spacing: 8) {
                HStack(spacing: -5) {
                    ForEach(book.people, id: \.self) { AvatarView(person: $0, size: 26) }
                }
                Text(book.people.map(lang.name).joined(separator: " · "))
                    .lineLimit(1).font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                Label("\(book.photos.count)", systemImage: "photo.on.rectangle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 12)
            ZStack {
                if let pic = book.picks.first {
                    Button { action(.photo(pic.id)) } label: {
                        VStack(spacing: 10) {
                            (PhotoFiles.image(pic.source) ?? Image(systemName: "photo"))
                                .resizable().scaledToFill().frame(width: width * 0.7, height: width * 0.48).clipped()
                            HStack {
                                Text("aimasho").font(.system(size: 17, weight: .heavy, design: .rounded)).foregroundStyle(Theme.binding)
                                Spacer()
                                Image(systemName: "heart").foregroundStyle(Theme.coral)
                            }
                        }
                        .frame(width: width * 0.7).padding(11).background(.white)
                        .overlay(alignment: .top) {
                            Rectangle().fill(.orange.opacity(0.42)).frame(width: 113, height: 26)
                                .rotationEffect(.degrees(5)).offset(y: -14)
                        }
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 5)
                        .rotationEffect(.degrees(-4))
                    }
                } else {
                    Button { action(.add) } label: {
                        Label(lang("첫 사진 넣기", "最初の写真を追加"), systemImage: "camera")
                            .frame(width: width * 0.7, height: width * 0.5).background(.white)
                    }
                }
                StickerImage(kind: "sun").frame(width: width * 0.18).rotationEffect(.degrees(-15))
                    .offset(x: -width * 0.34, y: -width * 0.25).allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 14)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(lang("한 사람 한 장", "ひとり一枚")).font(.headline)
                    Text(lang("별표한 사진만 리캡에 담겨요", "星のついた写真で振り返ろう"))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                recap
            }
        }
        .padding(32).frame(maxHeight: .infinity)
        .background { ZStack { Theme.paper; PaperTexture().opacity(0.42) } }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(6).padding(.bottom, 4)
        .background(Theme.binding, in: RoundedRectangle(cornerRadius: 11))
        .shadow(color: .black.opacity(0.13), radius: 8, y: 6)
    }

    private var controls: some View {
        HStack(spacing: 7) {
            if book.plan != nil {
                Button { action(.itinerary) } label: {
                    Label(lang("약속 기록", "予定の記録"), systemImage: "calendar.badge.checkmark")
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("diary.itinerary")
            } else if book.isSample {
                Button { action(.settings) } label: {
                    Label(lang("예시 일기", "サンプル"), systemImage: "info.circle")
                }
            } else {
                Label(lang("이 기기에 저장", "この端末に保存"), systemImage: "checkmark.circle")
            }
            Spacer(minLength: 4)
            if book.hours.count > 1 {
                Button { action(.show(book.hours[max(0, position - 1)], 0)) } label: {
                    Image(systemName: "chevron.left").frame(width: 36, height: 36).background(.white.opacity(0.7), in: Circle())
                }.disabled(position == 0).opacity(position == 0 ? 0.32 : 1).accessibilityLabel(lang("이전 시간", "前の時間"))
                Text(lang("시간순 보기", "時間順に見る")).lineLimit(1).minimumScaleFactor(0.8)
                Button { action(.show(book.hours[min(book.hours.count - 1, position + 1)], 0)) } label: {
                    Image(systemName: "chevron.right").frame(width: 36, height: 36).background(.white.opacity(0.7), in: Circle())
                }.disabled(position == book.hours.count - 1).opacity(position == book.hours.count - 1 ? 0.32 : 1)
                    .accessibilityLabel(lang("다음 시간", "次の時間"))
            } else {
                Text(lang("사진 \(book.photos.count)장", "写真 \(book.photos.count)枚"))
            }
        }.font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
    }
}
