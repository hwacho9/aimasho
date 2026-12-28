import SwiftUI

extension DiaryBook {
    func pageDayStamp(at hour: Int, lang: Language, compact: Bool = false) -> String {
        let date = day(for: hour)
        if compact {
            return date.formatted(.verbatim("\(month: .twoDigits).\(day: .twoDigits)", locale: lang.locale,
                                            timeZone: .gmt, calendar: .init(identifier: .gregorian)))
        }
        if lang == .en {
            var style = Date.FormatStyle.dateTime.year().month(.abbreviated).day().locale(lang.locale)
            style.timeZone = .gmt
            return date.formatted(style)
        }
        return date.formatted(.verbatim("\(year: .defaultDigits).\(month: .twoDigits).\(day: .twoDigits)",
                                        locale: lang.locale, timeZone: .gmt, calendar: .init(identifier: .gregorian)))
    }
}

enum DiaryAction {
    case home, library, companions, albumSettings, capture, stationery, recap, add, note, edit, export, stickers
    case show(Int, Int), photo(UUID), pick(UUID), removePhoto(UUID), move(DiarySticker), stick(String), unstick(UUID)
    case swapPhotos(UUID, UUID)
    case pagePlace(UUID, DiaryPagePosition, String)
    case removePage(DiaryPageRemoval), removeBook(UUID)
    case moveNote(DiaryNote), editNote(UUID)
}

struct DiaryPagePosition: Hashable {
    let hour: Int
    let pair: Int

    func neighbor(_ step: Int, in book: DiaryBook) -> Self? {
        if (0..<book.pageCount(at: hour)).contains(pair + step) {
            return Self(hour: hour, pair: pair + step)
        }
        let hours = book.hours
        guard let index = hours.firstIndex(of: hour), hours.indices.contains(index + step) else { return nil }
        let next = hours[index + step]
        return Self(hour: next, pair: step < 0 ? book.pageCount(at: next) - 1 : 0)
    }
}

enum DiaryPageSwipe {
    static func isHorizontal(_ delta: CGSize) -> Bool {
        abs(delta.width) > abs(delta.height) * 1.2
    }

    static func turn(_ delta: CGSize, predictedX: CGFloat, width: CGFloat) -> Int? {
        let x = delta.width
        guard isHorizontal(delta), abs(x) >= 18 else { return nil }
        let flick = x * predictedX > 0 && abs(predictedX) > width * 0.4
        guard abs(x) >= width * 0.24 || flick else { return nil }
        return x < 0 ? 1 : -1
    }

    static func offset(_ x: CGFloat, width: CGFloat, atEdge: Bool) -> CGFloat {
        if atEdge { return x * 0.3 / (1 + abs(x) / width) }
        return min(width, max(-width, x))
    }
}

struct DiaryPager: View {
    let book: DiaryBook
    let lang: Language
    let hour: Int
    let pair: Int
    let width: CGFloat
    let editing: Bool
    let action: (DiaryAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0

    var body: some View {
        let selected = DiaryPagePosition(hour: hour, pair: pair)
        let pages = (-1...1).compactMap { selected.neighbor($0, in: book) }
        let stride = width + 44
        // Keep the same sheet alive as it follows the finger into the center.
        // Only the selected sheet sets the vertical scroll height.
        ZStack(alignment: .top) {
            ForEach(pages, id: \.self) { page in
                let active = page == selected
                let earlier = (page.hour, page.pair) < (hour, pair)
                let shift: CGFloat = active ? 0 : (earlier ? -stride : stride)
                DiaryPage(book: book, lang: lang, hour: page.hour, pair: page.pair, width: width,
                          editing: active && editing, active: active, offset: $offset, action: action)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: active ? nil : 0, alignment: .top)
                    .offset(x: shift + (reduceMotion ? 0 : offset))
                    .accessibilityHidden(!active)
                    .allowsHitTesting(active)
                    .transition(.identity)
            }
        }
        .mask(Rectangle().padding(-16))
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: selected)
    }
}

private struct DiaryPage: View {
    let book: DiaryBook
    let lang: Language
    let hour: Int
    let pair: Int
    let width: CGFloat
    let editing: Bool
    let active: Bool
    @Binding var offset: CGFloat
    let action: (DiaryAction) -> Void

    private var scene: DiaryScene { book.scene(at: hour) }
    @State private var notesHidden = false
    @State private var editingPlace = false
    #if os(iOS)
    @State private var photoDrag: PhotoDrag?
    #else
    @GestureState private var photoDrag: PhotoDrag?
    #endif
    @GestureState private var dragging = false
    @State private var horizontal: Bool?
    private var photos: [DiaryPhoto] { book.pagePhotos(at: hour, page: pair) }
    private var notes: [DiaryNote] { book.pageNotes(at: hour, page: pair) }
    private var pageCount: Int { book.pageCount(at: hour) }
    private var contentWidth: CGFloat { width - (width > 420 ? 74 : 49) }
    private var spreadHeight: CGFloat { photos.count > 2 ? contentWidth * 1.18 : contentWidth * 0.76 + 6 }

    var body: some View {
        VStack(alignment: .leading, spacing: width > 450 ? 17 : 11) {
            timeStrip.highPriorityGesture(book.hours.count <= 4 ? flick : nil)
            heading.highPriorityGesture(flick)
            PhotoSpread(lang: lang, book: book, photos: photos, stickers: scene.stickers,
                        editing: editing, preview: !active, drag: active ? $photoDrag : nil, action: action)
                .frame(height: spreadHeight)
                .frame(height: spreadHeight + (notes.isEmpty ? 0 : 42), alignment: .top)
                .contentShape(Rectangle())
                .simultaneousGesture(flick)
                // Notes sit above the swipe target, so moving one never turns the page.
                .overlay {
                    if !notesHidden && !editing {
                        ScrapbookNotes(notes: notes, lang: lang, book: book, page: pair, action: action)
                    }
                }
                .onChange(of: active) { notesHidden = false }
                .onChange(of: notes.count) { notesHidden = false }
            if pageCount > 1 { pairSelector.highPriorityGesture(flick) }
            if editing { stickerRow } else {
                noteRow.highPriorityGesture(flick)
                controls.highPriorityGesture(flick)
            }
        }
        .frame(width: contentWidth)
        .padding(.leading, width > 420 ? 43 : 30).padding(.trailing, width > 420 ? 31 : 19)
        .padding(.vertical, width > 420 ? 32 : 20)
        .background {
            ZStack {
                PaperSurface(style: book.paperStyle)
                LinearGradient(colors: [.black.opacity(0.13), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.068, y: 0.5))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
        .background(Theme.paper.opacity(0.92), in: RoundedRectangle(cornerRadius: 7).offset(y: 3))
        .padding(6).padding(.bottom, 4)
        .background {
            RoundedRectangle(cornerRadius: 11).fill(book.paperStyle.binding)
                .contentShape(Rectangle()).simultaneousGesture(flick)
        }
        .overlay { BindingRings() }
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.12), radius: 8, y: 6)
        .onChange(of: dragging) { _, inProgress in
            // GestureState also resets when a scroll or system gesture cancels the drag.
            guard !inProgress else { return }
            horizontal = nil
            if offset != 0 {
                withAnimation(.smooth(duration: 0.22)) { offset = 0 }
            }
        }
    }

    private var flick: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .global)
            .updating($dragging) { _, inProgress, _ in inProgress = true }
            .onChanged { value in
                // Decide once. A vertical scroll or a held photo owns the whole drag.
                if horizontal == nil {
                    horizontal = active && !editing && photoDrag == nil && DiaryPageSwipe.isHorizontal(value.translation)
                }
                guard horizontal == true, active, !editing, photoDrag == nil else { return }
                let x = value.translation.width
                let page = DiaryPagePosition(hour: hour, pair: pair)
                let edge = page.neighbor(x < 0 ? 1 : -1, in: book) == nil
                offset = DiaryPageSwipe.offset(x, width: width + 44, atEdge: edge)
            }
            .onEnded { value in
                defer { horizontal = nil }
                guard horizontal == true, active, !editing, photoDrag == nil,
                      let step = DiaryPageSwipe.turn(value.translation,
                                                    predictedX: value.predictedEndTranslation.width, width: width),
                      let page = DiaryPagePosition(hour: hour, pair: pair).neighbor(step, in: book)
                else { return }
                offset = 0
                if step < 0 { DiaryAnalytics.shared.action(.pageSwipePrevious) }
                else { DiaryAnalytics.shared.action(.pageSwipeNext) }
                action(.show(page.hour, page.pair))
            }
    }

    @ViewBuilder private var timeStrip: some View {
        if book.hours.count <= 4 {
            HStack(spacing: 0) { marks }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) { marks }
                }
                .onChange(of: hour, initial: true) { _, target in
                    proxy.scrollTo(target, anchor: .center)
                }
            }
        }
    }

    private var marks: some View {
        let hours = book.hours
        let dated = book.hasOtherDays
        return ForEach(hours, id: \.self) { value in
            let active = value == hour
            let time = book.pictures(at: value).first?.time ?? String(
                format: "%02d:%02d", DiaryTimeline.clockHour(value), value == book.startMinute / 60 ? book.startMinute % 60 : 0
            )
            Button {
                DiaryAnalytics.shared.action(.hourSelect)
                action(.show(value, 0))
            } label: {
                VStack(spacing: dated ? 1 : 5) {
                    ZStack {
                        HStack(spacing: 0) {
                            Rectangle().opacity(value == hours.first ? 0 : 1)
                            Rectangle().opacity(value == hours.last ? 0 : 1)
                        }.frame(height: 1.4).foregroundStyle(Theme.muted.opacity(0.4))
                        Circle().fill(active ? Theme.coral : Theme.paper)
                            .stroke(active ? Theme.coral : Theme.muted.opacity(0.75), lineWidth: 1.6)
                            .frame(width: 9, height: 9)
                        if active {
                            Circle().stroke(Theme.coral.opacity(0.18), lineWidth: 3).frame(width: 15, height: 15)
                        }
                    }.frame(height: 18)
                    if dated {
                        Text(verbatim: book.pageDayStamp(at: value, lang: lang, compact: true))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(active ? Theme.coral : Theme.muted)
                    }
                    Text(time).font(.system(size: 13, weight: active ? .bold : .medium, design: .monospaced))
                        .foregroundStyle(active ? Theme.coral : Theme.muted)
                }
                .frame(width: hours.count <= 4 ? contentWidth / CGFloat(hours.count) : 64, height: dated ? 52 : 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(dated ? book.pageDayStamp(at: value, lang: lang) + " " + time : time)
            .accessibilityIdentifier("diary.hour.\(value)")
            .accessibilityAddTraits(active ? .isSelected : [])
            .id(value)
        }
    }

    private var pagePlace: String? { book.pagePlace(at: hour, page: pair) }
    private var placeTitle: String { lang("이 페이지의 장소", "このページの場所", "Page location") }

    private var photoPlaces: [String] {
        var names: [String] = []
        for photo in photos {
            if let name = DiaryPlace.normalized(photo.place), !names.contains(name) { names.append(name) }
        }
        return names
    }

    private var placeButton: some View {
        Button {
            DiaryAnalytics.shared.action(.placeOpen)
            editingPlace = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: pagePlace == nil ? "mappin.and.ellipse" : "mappin")
                    .font(.system(size: pagePlace == nil ? 17 : 13, weight: .semibold))
                if let pagePlace {
                    Text(verbatim: pagePlace).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.teal)
            .padding(.horizontal, pagePlace == nil ? 0 : 9)
            .frame(minWidth: 33, minHeight: 33)
            .background(Theme.teal.opacity(0.08), in: Capsule())
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .frame(maxWidth: pagePlace == nil ? 44 : contentWidth * 0.41, alignment: .trailing)
        .accessibilityLabel(placeTitle)
        .accessibilityValue(pagePlace ?? lang("장소 추가", "場所を追加", "Add a place"))
        .accessibilityIdentifier("diary.page.place")
    }

    private var heading: some View {
        headingRow
        .sheet(isPresented: $editingPlace) {
            DiaryPlaceEditor(lang: lang, shared: book.sharing != nil,
                             place: Binding(get: { pagePlace ?? "" }, set: {
                                 action(.pagePlace(book.id, DiaryPagePosition(hour: hour, pair: pair), $0))
                             }), title: placeTitle, photoPlaces: photoPlaces)
                .diarySheet()
                #if os(iOS)
                .presentationDetents([.medium, .large])
                #endif
        }
    }

    private var headingRow: some View {
        HStack(spacing: 6) {
            Button { action(.edit) } label: {
                let prompt = pagePlace == nil ? lang("이 순간에 제목 붙이기", "この瞬間にタイトルを", "Give this moment a title")
                                              : lang("제목 추가", "タイトルを追加", "Add a title")
                Text(scene.title.isEmpty ? prompt : scene.title)
                    .font(.system(size: width > 430 ? 26 : min(21, contentWidth * 0.077), weight: .heavy, design: .rounded))
                    .tracking(-0.7).lineLimit(2).minimumScaleFactor(0.78)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            }.accessibilityHint(lang("장면 제목 수정", "タイトルを変更", "Edit scene title"))
            placeButton.layoutPriority(1)
            Button { action(photos.isEmpty ? .edit : .export) } label: {
                Image(systemName: photos.isEmpty ? "pencil" : "square.and.arrow.down")
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.teal)
                    .frame(width: 33, height: 33).background(Theme.paper, in: Circle())
                    .overlay(Circle().stroke(Theme.teal.opacity(0.3))).frame(width: 38, height: 42)
            }.accessibilityLabel(photos.isEmpty ? lang("제목 수정", "タイトルを変更", "Edit title") : lang("이 페이지 저장", "ページを保存", "Save this page"))
                .accessibilityIdentifier("diary.export")
        }
    }

    private var pairSelector: some View {
        HStack {
            Spacer()
            Button {
                DiaryAnalytics.shared.action(.pagePrevious)
                action(.show(hour, pair - 1))
            } label: {
                Image(systemName: "chevron.left").frame(width: 40, height: 34)
            }.disabled(pair == 0).accessibilityLabel(lang("이전 페이지", "前のページ", "Previous page"))
                .accessibilityIdentifier("diary.page.previous")
            Text("\(pair + 1) / \(pageCount)").font(.caption.bold().monospacedDigit())
            Button {
                DiaryAnalytics.shared.action(.pageNext)
                action(.show(hour, pair + 1))
            } label: {
                Image(systemName: "chevron.right").frame(width: 40, height: 34)
            }.disabled(pair >= pageCount - 1).accessibilityLabel(lang("다음 페이지", "次のページ", "Next page"))
                .accessibilityIdentifier("diary.page.next")
            Spacer()
        }.foregroundStyle(Theme.teal)
    }

    private var noteRow: some View {
        HStack(spacing: 5) {
            Button { action(.note) } label: {
                HStack(spacing: 6) {
                    if notes.isEmpty {
                        Text(lang("이 순간 기억하고 싶은 말은?", "このときのひと言は？", "What do you want to remember?"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    } else {
                        Text(lang("한마디 \(notes.count)", "ひと言 \(notes.count)", lang.count(notes.count, "note"))).font(.caption.bold())
                        if !notesHidden && (book.sharing == nil || notes.contains { $0.person == 0 }) {
                            Text(lang("끌어서 옮겨요", "ドラッグで移動", "Drag to move")).font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "pencil")
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("diary.notes")
            if !notes.isEmpty {
                Button {
                    if notesHidden { DiaryAnalytics.shared.action(.notesShow) }
                    else { DiaryAnalytics.shared.action(.notesHide) }
                    notesHidden.toggle()
                } label: {
                    Image(systemName: notesHidden ? "eye" : "eye.slash")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(notesHidden ? lang("한마디 표시", "ひと言を表示", "Show notes") : lang("한마디 숨기기", "ひと言を隠す", "Hide notes"))
                .accessibilityIdentifier("diary.notes.visibility")
            }
        }
        .foregroundStyle(Theme.teal)
        .overlay(alignment: .bottom) {
            Rectangle().stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                .frame(height: 0)
        }
    }

    @ViewBuilder private var controls: some View {
        if contentWidth < 265 {
            actionBar.labelStyle(.titleOnly)
        } else {
            actionBar
        }
    }

    private var actionBar: some View {
        HStack(spacing: 5) {
            Button { action(.note) } label: {
                Label(lang("한마디", "ひと言", "Note"), systemImage: "pencil").frame(minHeight: 44)
            }.accessibilityIdentifier("diary.note.add")
            Spacer(minLength: 1)
            Button { action(.stickers) } label: {
                Label(lang("스티커", "シール", "Sticker"), systemImage: "face.smiling").frame(minHeight: 44)
            }.accessibilityIdentifier("diary.stickers")
            Spacer(minLength: 1)
            Button { action(.add) } label: {
                HStack(spacing: 4) {
                    if contentWidth >= 225 { Image(systemName: "plus") }
                    Text(book.isSample ? lang("오늘 추가", "今日に追加", "Add to today") : lang("사진 추가", "写真を追加", "Add photo"))
                }
            }
            .buttonStyle(ActionPill()).accessibilityIdentifier("diary.add")
        }
        .font(.system(size: width < 340 ? 13 : 15, weight: .semibold))
        .foregroundStyle(Theme.teal).lineLimit(1).minimumScaleFactor(0.7)
        .padding(.top, 5)
    }

    private var stickerRow: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(DiarySticker.kinds, id: \.self) { kind in
                        Button { action(.stick(kind)) } label: {
                            StickerImage(kind: kind).frame(width: 41, height: 41).padding(.vertical, 3)
                        }
                        .accessibilityIdentifier("sticker." + kind)
                        .accessibilityLabel(DiarySticker.label(for: kind, lang: lang))
                    }
                }
            }
            HStack {
                Text(lang("끌어서 붙이기", "ドラッグして貼る", "Drag to place"))
                    .font(.footnote).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                if let last = scene.stickers.last {
                    Button { action(.unstick(last.id)) } label: {
                        Image(systemName: "arrow.uturn.backward").frame(width: 42, height: 44)
                    }
                    .accessibilityLabel(lang("마지막 스티커 떼기", "最後のシールをはがす", "Remove last sticker"))
                    .accessibilityIdentifier("sticker.undo")
                }
                Button { action(.stickers) } label: {
                    Label(lang("완료", "完了", "Done"), systemImage: "checkmark")
                }.buttonStyle(ActionPill(tint: Theme.teal)).accessibilityIdentifier("sticker.done")
            }
        }
    }
}
