import SwiftUI

struct CaptureLabel: View {
    let lang: Language
    var body: some View {
        HStack(spacing: 5) {
            #if os(iOS)
            Image(systemName: "camera.fill")
            Text(lang("지금 찍기", "今撮る"))
            #else
            Image(systemName: "photo.badge.plus")
            Text(lang("오늘 기록", "今日の記録"))
            #endif
        }
    }
}

struct BookView: View {
    let lang: Language
    let book: DiaryBook
    let hour: Int
    let pair: Int
    let editing: Bool
    var syncIssue: DiaryServiceError? = nil
    let action: (DiaryAction) -> Void

    private var position: Int { book.hours.firstIndex(of: hour) ?? 0 }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 820
            let width = wide ? min(510, proxy.size.width * 0.46 - 12) : min(494, max(240, proxy.size.width - 44))
            VStack(spacing: 0) {
                bar(wide: wide, compact: proxy.size.width < 380)
                if let shared = book.sharing {
                    Button { action(.companions) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: syncIssue != nil ? "icloud.slash" : "person.2.fill")
                            if let syncIssue {
                                Text(syncIssue.diaryMessage(lang))
                            } else if book.hasPendingEdits {
                                Text(lang("이 기기에 저장됨 · 공유 대기 중", "端末に保存済み · 共有待ち"))
                            } else {
                                Text(lang("함께 쓰는 일기 · \(book.people.count)명", "みんなの日記 · \(book.people.count)人"))
                            }
                            Spacer()
                            Text(shared.isOwner ? lang("친구 초대", "友だちを招待") : lang("참여자", "メンバー")).fixedSize()
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption.bold()).foregroundStyle(Theme.teal).padding(.horizontal, 20)
                        .frame(maxWidth: 680, minHeight: 44).contentShape(Rectangle())
                    }
                    .frame(maxWidth: .infinity).background(Theme.linen)
                    .accessibilityIdentifier("diary.shared")
                }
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
        .background { ZStack { book.paperStyle.desk; PaperTexture() }.ignoresSafeArea() }
        .environment(\.diaryPaper, book.paperStyle)
        .foregroundStyle(Theme.ink).buttonStyle(.plain)
    }

    private func bar(wide: Bool, compact: Bool) -> some View {
        HStack(spacing: wide ? 22 : compact ? 6 : 9) {
            Button { action(.home) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").fontWeight(.bold)
                    Text(lang("홈", "ホーム"))
                }.frame(minWidth: 44, minHeight: 44)
            }.accessibilityIdentifier("diary.home")
            if !compact { Divider().frame(height: 21) }
            Button { action(.library) } label: {
                HStack(spacing: 6) {
                    if wide { Image(systemName: "book.closed") }
                    Text(lang("사진첩", "アルバム"))
                }.frame(minHeight: 44)
            }.accessibilityIdentifier("diary.library")
            if !book.isSample {
                Button { action(.companions) } label: {
                    Image(systemName: book.people.count > 1 ? "person.2.fill" : "person.badge.plus")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(book.sharing != nil ? lang("함께 쓰는 친구", "参加者")
                                    : lang("함께한 친구 수정", "一緒にいた友だちを編集"))
                .accessibilityValue(book.people.filter { $0 > 0 }.map(lang.name).joined(separator: ", "))
                .accessibilityIdentifier("diary.companions")
            }
            Spacer(minLength: 1)
            Button { action(.capture) } label: {
                CaptureLabel(lang: lang)
                    .padding(.horizontal, compact ? 9 : 13).frame(height: 39)
                    .foregroundStyle(.white).background(Theme.coral, in: Capsule())
                    .frame(minHeight: 44)
            }
            .accessibilityHint(book.sharing == nil ? lang("오늘 일기에 바로 추가", "今日の日記に追加")
                               : lang("이 일기의 참여자 모두에게 공유", "この日記の参加者全員に共有"))
            .accessibilityIdentifier("diary.capture")
            Button { action(.settings) } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 21))
                    .frame(width: 32, height: 44)
            }.accessibilityLabel(lang("일기 설정", "日記の設定")).accessibilityIdentifier("diary.settings")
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
                HStack(spacing: 6) {
                    if book.isSample {
                        Text(lang("예시", "見本"))
                            .font(.caption2.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(book.paperStyle.binding, in: Capsule())
                    } else if Calendar.current.isDateInToday(book.calendarDate()) {
                        Text(lang("오늘", "今日")).font(.caption.bold()).foregroundStyle(Theme.coral)
                    }
                    Text(book.calendarDate().formatted(.verbatim("\(year: .defaultDigits).\(month: .twoDigits).\(day: .twoDigits)", locale: lang.locale, timeZone: .current, calendar: .init(identifier: .gregorian))))
                        .font(.system(size: wide ? 15 : 12, weight: .bold, design: .monospaced))
                        .tracking(0.6).foregroundStyle(book.paperStyle.binding)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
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
                    ForEach(book.people.prefix(4), id: \.self) { AvatarView(person: $0, size: 26) }
                }
                Text(book.people.map(lang.name).joined(separator: " · "))
                    .lineLimit(1).font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                Label("\(book.photos.count)", systemImage: "photo.on.rectangle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 12)
            ZStack {
                if let pic = book.picks.first ?? book.photos.first {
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
                            Rectangle().fill(book.paperStyle.tapeB.opacity(0.62)).frame(width: 113, height: 26)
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
                    Text(lang("한 장으로 보는 하루", "一枚で振り返る一日")).font(.headline)
                    Text(lang("사진을 네 장까지 골라보세요", "写真を4枚まで選べます"))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                recap
            }
        }
        .padding(32).frame(maxHeight: .infinity)
        .background { ZStack { book.paperStyle.page; PaperTexture().opacity(0.42) } }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(6).padding(.bottom, 4)
        .background(book.paperStyle.binding, in: RoundedRectangle(cornerRadius: 11))
        .shadow(color: .black.opacity(0.13), radius: 8, y: 6)
    }

    private var controls: some View {
        HStack(spacing: 7) {
            Button { action(.stationery) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "paintpalette")
                    Text(lang("종이 바꾸기", "用紙を変える"))
                }
                .padding(.horizontal, 10).frame(height: 36)
                .background(.white.opacity(0.7), in: Capsule()).frame(minHeight: 44)
            }
            .accessibilityIdentifier("diary.paper")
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
                Label(lang("사진 \(book.photos.count)장", "写真 \(book.photos.count)枚"), systemImage: "photo.on.rectangle")
            }
        }.font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
    }
}
