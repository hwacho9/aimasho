import SwiftUI

struct CaptureLabel: View {
    let lang: Language
    var inDiary = false
    var body: some View {
        #if os(iOS)
        Label(lang("지금 찍기", "今撮る", "Take photo"), systemImage: "camera.fill")
        #else
        Label(inDiary ? lang("사진 추가", "写真を追加", "Add photos") : lang("오늘 기록", "今日の記録", "Add to today"),
              systemImage: "photo.badge.plus")
        #endif
    }
}

struct BookView: View {
    static let pageBarHeight: CGFloat = 44

    let lang: Language
    let book: DiaryBook
    let hour: Int
    let pair: Int
    let editing: Bool
    let pageRemoval: DiaryPageRemoval?
    let friends: [Int: String]
    var syncIssue: DiaryServiceError? = nil
    let action: (DiaryAction) -> Void
    @State private var pendingPage: DiaryPageRemoval?
    @State private var pendingBook: DiaryBook?
    @State private var protectedPage = false

    private var blank: Bool { book.photos.isEmpty && book.scenes.values.allSatisfy(\.isEmpty) }

    private var visiblePeople: [Int] {
        book.people.filter { $0 == 0 || book.sharing != nil || friends[$0] != nil }
    }

    private func personName(_ id: Int) -> String {
        if book.sharing == nil, let name = friends[id] { return name }
        return book.participantName(id, lang: lang)
    }

    private var position: Int { book.hours.firstIndex(of: hour) ?? 0 }

    private var captureHint: String {
        if book.isSample { return lang("오늘 일기에 바로 추가", "今日の日記に追加", "Add to today’s diary") }
        if book.sharing != nil {
            return lang("이 일기의 참여자 모두에게 공유", "この日記の参加者全員に共有", "Share with everyone in this diary")
        }
        return lang("지금 열린 일기에 추가", "開いている日記に追加", "Add to this diary")
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 820
            let width = wide ? min(510, proxy.size.width * 0.46 - 12) : min(494, max(240, proxy.size.width - 44))
            VStack(spacing: 0) {
                bar(wide: wide, compact: proxy.size.width < 380)
                if !book.isSample {
                    Button { action(.companions) } label: {
                        HStack(spacing: 7) {
                            let pending = book.sharing?.pendingPeople ?? []
                            if book.sharing == nil {
                                Image(systemName: "lock")
                                Text(lang("나만 보는 중", "自分だけに表示", "Only you"))
                            } else if let syncIssue {
                                Image(systemName: "icloud.slash")
                                Text(syncIssue.diaryMessage(lang))
                            } else if book.hasPendingEdits {
                                Image(systemName: "icloud.and.arrow.up")
                                Text(lang("이 기기에 저장됨 · 공유 대기 중", "端末に保存済み · 共有待ち", "Saved here · Waiting to sync"))
                            } else if !pending.isEmpty {
                                Image(systemName: "envelope")
                                let names = pending.compactMap { friends[$0] }.joined(separator: " · ")
                                Text(lang("\(names) · 초대 중", "\(names) · 招待中", "Invited · \(names)"))
                                    .lineLimit(2)
                            } else {
                                Image(systemName: "person.2.fill")
                                Text(lang("\(book.people.count)명 참여 중", "\(book.people.count)人が参加中",
                                          lang.count(book.people.count, "member")))
                            }
                            Spacer()
                            Text(book.sharing?.isOwner == false ? lang("참여자", "メンバー", "Members")
                                 : lang("친구 초대", "友だちを招待", "Invite friends")).fixedSize()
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
                            DiaryPager(book: book, lang: lang, hour: hour, pair: pair,
                                       width: width, editing: editing, action: action)
                        }
                        .padding(.horizontal, 12)
                        if book.hours.count > 1 {
                            timeControls
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                        }
                    }
                    .padding(.top, wide ? 30 : 19)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity)
                }
                // Keep actions outside the scroll area and let the desk show through to the home indicator.
                pageControls
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                    .frame(width: width + 6, height: Self.pageBarHeight)
            }
        }
        .background { ZStack { book.paperStyle.desk; PaperTexture() }.ignoresSafeArea() }
        .environment(\.diaryPaper, book.paperStyle)
        .foregroundStyle(Theme.ink).buttonStyle(.plain)
        .alert(lang("이 페이지를 삭제할까요?", "このページを削除しますか？", "Delete this page?"), isPresented: Binding(
            get: { pendingPage != nil }, set: { if !$0 { pendingPage = nil } }
        ), presenting: pendingPage) { target in
            Button(lang("페이지 삭제", "ページを削除", "Delete page"), role: .destructive) {
                DiaryAnalytics.shared.action(.pageDeleteConfirm)
                action(.removePage(target))
            }
            .accessibilityIdentifier("diary.page.confirm")
            Button(lang("취소", "キャンセル", "Cancel"), role: .cancel) {
                DiaryAnalytics.shared.action(.pageDeleteCancel)
            }
            .accessibilityIdentifier("diary.page.cancel")
        } message: { target in
            Text(deletionMessage(target))
        }
        .alert(lang("친구의 기록이 있어요", "友だちの記録があります", "This page has your friends’ entries"), isPresented: $protectedPage) {
            Button(lang("확인", "閉じる", "OK"), role: .cancel) {}
        } message: {
            Text(lang("친구의 사진이나 한마디가 삭제되거나 다른 페이지로 이동할 수 있어요. 내가 올린 사진과 한마디만 개별 삭제할 수 있어요.",
                      "友だちの写真やひと言が消えたり、別のページに移動したりするため、このページは削除できません。自分の写真やひと言は個別に削除できます。",
                      "Deleting this page could remove or move a friend’s photos or notes. You can delete your own photos and notes one at a time."))
        }
        .diaryDeleteConfirmation(lang: lang, removal: $pendingBook) { action(.removeBook($0)) }
    }

    private func deletionMessage(_ target: DiaryPageRemoval) -> String {
        let count = lang("사진 \(target.photoCount)장 · 한마디 \(target.noteCount)개",
                         "写真\(target.photoCount)枚・ひと言\(target.noteCount)件",
                         "\(lang.count(target.photoCount, "photo")) · \(lang.count(target.noteCount, "note"))")
        let scope = target.clearsScene
            ? lang("이 시간대의 제목과 스티커도 함께 삭제돼요.", "この時間帯のタイトルとシールも削除されます。",
                   "The title and stickers for this hour will also be deleted.")
            : lang("다른 페이지와 공통 제목, 스티커는 남아요.", "ほかのページと共通のタイトル、シールは残ります。",
                   "The other pages will keep their title and stickers.")
        let audience = book.sharing != nil
            ? lang("모든 참여자의 일기에 적용돼요.", "参加者全員の日記に反映されます。",
                   "This affects everyone in the shared diary.")
            : (book.hours.count == 1 && target.clearsScene
               ? lang("일기 한 권은 빈 상태로 남아요.", "日記は空のまま残ります。", "The diary will be empty.") : "")
        let warning = lang("삭제 후 복구할 수 없어요. 사진 앱의 원본은 남아요.",
                           "削除すると元に戻せません。写真アプリの元の写真は残ります。",
                           "You can’t undo this. Originals in Photos will stay there.")
        let place = target.hasPlace ? lang("이 페이지의 장소도 삭제돼요.", "このページの場所も削除されます。",
                                            "The place for this page will also be removed.") : ""
        return [count, scope, place, audience, warning].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func requestPageDeletion() {
        DiaryAnalytics.shared.action(.pageDeleteRequest)
        if let pageRemoval { pendingPage = pageRemoval }
        else if !blank {
            DiaryAnalytics.shared.action(.pageDeleteBlocked)
            protectedPage = true
        }
    }

    private func requestBookDeletion() {
        DiaryAnalytics.shared.action(.albumDeleteRequest)
        pendingBook = book
    }

    private func bar(wide: Bool, compact: Bool) -> some View {
        HStack(spacing: wide ? 22 : compact ? 6 : 9) {
            Button { action(.home) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").fontWeight(.bold)
                    Text(lang("홈", "ホーム", "Home"))
                }.frame(minWidth: 44, minHeight: 44)
            }.accessibilityIdentifier("diary.home")
            if !compact { Divider().frame(height: 21) }
            Button { action(.library) } label: {
                HStack(spacing: 6) {
                    if wide { Image(systemName: "book.closed") }
                    Text(lang("사진첩", "アルバム", "Album"))
                }.frame(minHeight: 44)
            }.accessibilityIdentifier("diary.library")
            Spacer(minLength: 1)
            Button { action(.capture) } label: {
                ViewThatFits(in: .horizontal) {
                    CaptureLabel(lang: lang, inDiary: !book.isSample).fixedSize().padding(.horizontal, compact ? 9 : 13)
                    CaptureLabel(lang: lang, inDiary: !book.isSample).labelStyle(.iconOnly).frame(width: 44)
                }
                .frame(height: 39)
                .foregroundStyle(.white).background(Theme.coral, in: Capsule())
                .frame(minHeight: 44)
            }
            .accessibilityHint(captureHint)
            .accessibilityIdentifier("diary.capture")
            if !book.isSample {
                Button { action(.albumSettings) } label: {
                    HStack(spacing: 5) {
                        if !compact { Image(systemName: "gearshape").accessibilityHidden(true) }
                        Text(lang.diarySettingsTitle)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("diary.albumSettings")
            }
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
                        Text(lang("예시", "見本", "Sample"))
                            .font(.caption2.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(book.paperStyle.binding, in: Capsule())
                    } else if book.day(for: hour) == DiaryTimeline.day(of: .now) {
                        Text(lang("오늘", "今日", "Today")).font(.caption.bold()).foregroundStyle(Theme.coral)
                    }
                    Text(verbatim: book.pageDayStamp(at: hour, lang: lang))
                        .font(.system(size: wide ? 15 : 12, weight: .bold, design: .monospaced))
                        .tracking(0.6).foregroundStyle(book.paperStyle.binding)
                        .accessibilityIdentifier("diary.page.day")
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                Text(book.title)
                    .font(.system(size: wide ? 32 : 25, weight: .heavy, design: .rounded))
                    .tracking(-0.9).lineLimit(2).minimumScaleFactor(0.75)
                if let place = book.displayPlace {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "mappin.and.ellipse").accessibilityHidden(true)
                        Text(verbatim: place)
                            .lineLimit(2).multilineTextAlignment(.leading)
                            .accessibilityIdentifier("diary.place")
                    }
                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.teal)
                }
            }
            Spacer(minLength: 0)
            if !wide { recap }
        }
    }

    private var recap: some View {
        Button { action(.recap) } label: {
            HStack(spacing: 5) {
                Image(systemName: "star.fill").foregroundStyle(Theme.gold)
                Text(lang("리캡", "振り返り", "Recap")).lineLimit(1)
            }.fixedSize()
        }.buttonStyle(ActionPill(tint: Theme.teal)).accessibilityIdentifier("diary.recap")
    }

    private func cover(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            bookTitle(wide: true)
            HStack(spacing: 8) {
                HStack(spacing: -5) {
                    ForEach(visiblePeople.prefix(4), id: \.self) { id in
                        AvatarView(person: id, size: 26, name: personName(id))
                    }
                }
                Text(visiblePeople.map(personName).joined(separator: " · "))
                    .lineLimit(1).font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                Label("\(book.photos.count)", systemImage: "photo.on.rectangle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 12)
            ZStack {
                if let pic = book.picks.first ?? book.photos.first {
                    Button { action(.photo(pic.id)) } label: {
                        let cover = FittedPhoto(PhotoFiles.raster(pic.source), width: width * 0.7,
                                                height: width * 0.48, minimumWidth: 124)
                        VStack(spacing: 10) {
                            cover
                            HStack {
                                Text(verbatim: Brand.name).font(.system(size: 17, weight: .heavy, design: .rounded)).foregroundStyle(Theme.binding)
                                Spacer()
                                Image(systemName: "heart").foregroundStyle(Theme.coral)
                            }
                        }
                        .frame(width: cover.size.width).padding(11).background(.white)
                        .overlay(alignment: .top) {
                            Rectangle().fill(book.paperStyle.tapeB.opacity(0.62)).frame(width: 113, height: 26)
                                .rotationEffect(.degrees(5)).offset(y: -14)
                        }
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 5)
                        .rotationEffect(.degrees(-4))
                    }
                    .accessibilityLabel(book.participantName(pic.person, lang: lang) + " " + pic.time)
                } else {
                    Button { action(.add) } label: {
                        Label(lang("첫 사진 넣기", "最初の写真を追加", "Add your first photo"), systemImage: "camera")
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
                    Text(lang("한 장으로 보는 하루", "一枚で振り返る一日", "Your day in one picture")).font(.headline)
                    Text(lang("사진을 네 장까지 골라보세요", "写真を4枚まで選べます", "Choose up to 4 photos"))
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

    private var pageControls: some View {
        HStack(spacing: 7) {
            Button { action(.stationery) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "paintpalette")
                    Text(lang("종이 바꾸기", "用紙を変える", "Change paper"))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 10).frame(height: 36)
                .background(.white.opacity(0.7), in: Capsule())
                .frame(height: Self.pageBarHeight).contentShape(Rectangle())
            }
            .accessibilityIdentifier("diary.paper")
            Spacer(minLength: 4)
            if book.hours.count == 1 {
                Text(lang("사진 \(book.photos.count)장", "写真 \(book.photos.count)枚",
                          lang.count(book.photos.count, "photo")))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            if !blank || book.sharing == nil {
                if book.hours.count == 1 { Spacer(minLength: 4) }
                Button(role: .destructive) {
                    if blank { requestBookDeletion() } else { requestPageDeletion() }
                } label: {
                    Label(blank ? lang("빈 일기 삭제", "空の日記を削除", "Delete empty diary") : lang("페이지 삭제", "ページを削除", "Delete page"),
                          systemImage: "trash")
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 11).frame(height: 36)
                        .background(.white.opacity(0.8), in: Capsule())
                        .frame(height: Self.pageBarHeight).contentShape(Rectangle())
                }
                .foregroundStyle(Color(red: 0.72, green: 0.17, blue: 0.12))
                .accessibilityIdentifier(blank ? "diary.empty.delete" : "diary.page.delete")
            }
        }
    }

    private var timeControls: some View {
        HStack(spacing: 12) {
            Button {
                DiaryAnalytics.shared.action(.hourPrevious)
                action(.show(book.hours[max(0, position - 1)], 0))
            } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 36).background(.white.opacity(0.7), in: Circle())
            }.disabled(position == 0).opacity(position == 0 ? 0.32 : 1).accessibilityLabel(lang("이전 시간", "前の時間", "Previous hour"))
            Text(lang("시간순 보기", "時間順に見る", "Timeline")).lineLimit(1).minimumScaleFactor(0.8)
            Text("\(position + 1)/\(book.hours.count)").monospacedDigit().foregroundStyle(Theme.muted)
            Button {
                DiaryAnalytics.shared.action(.hourNext)
                action(.show(book.hours[min(book.hours.count - 1, position + 1)], 0))
            } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 36).background(.white.opacity(0.7), in: Circle())
            }.disabled(position == book.hours.count - 1).opacity(position == book.hours.count - 1 ? 0.32 : 1)
                .accessibilityLabel(lang("다음 시간", "次の時間", "Next hour"))
        }
    }
}
