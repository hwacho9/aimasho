import SwiftUI

enum DiaryAction {
    case home, library, companions, settings, capture, stationery, recap, add, note, edit, export, stickers
    case show(Int, Int), photo(UUID), pick(UUID), move(DiarySticker), stick(String), unstick(UUID)
    case moveNote(DiaryNote), editNote(UUID)
}

struct DiaryPage: View {
    let book: DiaryBook
    let lang: Language
    let hour: Int
    let pair: Int
    let width: CGFloat
    let editing: Bool
    let action: (DiaryAction) -> Void

    private var scene: DiaryScene { book.scene(at: hour) }
    @State private var notesHidden = false
    private var photos: [DiaryPhoto] { book.pagePhotos(at: hour, page: pair) }
    private var notes: [DiaryNote] { book.pageNotes(at: hour, page: pair) }
    private var pageCount: Int { book.pageCount(at: hour) }
    private var position: Int { book.hours.firstIndex(of: hour) ?? 0 }
    private var contentWidth: CGFloat { width - (width > 420 ? 74 : 49) }
    private var spreadHeight: CGFloat { photos.count > 2 ? contentWidth * 1.18 : contentWidth * 0.76 + 6 }

    var body: some View {
        VStack(alignment: .leading, spacing: width > 450 ? 17 : 11) {
            timeStrip
            heading
            PhotoSpread(lang: lang, photos: photos, stickers: scene.stickers, editing: editing, action: action)
                .frame(height: spreadHeight)
                .frame(height: spreadHeight + (notes.isEmpty ? 0 : 42), alignment: .top)
                .contentShape(Rectangle())
                .simultaneousGesture(flick)
                // Notes sit above the swipe target, so moving one never turns the page.
                .overlay {
                    if !notesHidden && !editing {
                        ScrapbookNotes(notes: notes, lang: lang, shared: book.sharing != nil, page: pair, action: action)
                    }
                }
                .id("\(hour)-\(pair)")
                .onChange(of: hour) { notesHidden = false }
                .onChange(of: pair) { notesHidden = false }
                .onChange(of: notes.count) { notesHidden = false }
            if pageCount > 1 { pairSelector }
            if editing { stickerRow } else { noteRow; controls }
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
        .background(book.paperStyle.binding, in: RoundedRectangle(cornerRadius: 11))
        .overlay { BindingRings() }
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.12), radius: 8, y: 6)
    }

    private var flick: some Gesture {
        DragGesture(minimumDistance: 28).onEnded { value in
            let dx = value.translation.width
            guard !editing, abs(dx) > 48, abs(dx) > 1.5 * abs(value.translation.height) else { return }
            let delta = dx < 0 ? 1 : -1
            if (0..<pageCount).contains(pair + delta) {
                action(.show(hour, pair + delta))
            } else if book.hours.indices.contains(position + delta) {
                let next = book.hours[position + delta]
                let lastPair = max(0, book.pageCount(at: next) - 1)
                action(.show(next, delta < 0 ? lastPair : 0))
            }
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
        ForEach(book.hours, id: \.self) { value in
            let active = value == hour
            let time = book.pictures(at: value).first?.time ?? String(format: "%02d:%02d", value, value == book.startMinute / 60 ? book.startMinute % 60 : 0)
            Button { action(.show(value, 0)) } label: {
                VStack(spacing: 5) {
                    ZStack {
                        HStack(spacing: 0) {
                            Rectangle().opacity(value == book.hours.first ? 0 : 1)
                            Rectangle().opacity(value == book.hours.last ? 0 : 1)
                        }.frame(height: 1.4).foregroundStyle(Theme.muted.opacity(0.4))
                        Circle().fill(active ? Theme.coral : Theme.paper)
                            .stroke(active ? Theme.coral : Theme.muted.opacity(0.75), lineWidth: 1.6)
                            .frame(width: 9, height: 9)
                        if active {
                            Circle().stroke(Theme.coral.opacity(0.18), lineWidth: 3).frame(width: 15, height: 15)
                        }
                    }.frame(height: 18)
                    Text(time).font(.system(size: 13, weight: active ? .bold : .medium, design: .monospaced))
                        .foregroundStyle(active ? Theme.coral : Theme.muted)
                }
                .frame(width: book.hours.count <= 4 ? contentWidth / CGFloat(book.hours.count) : 64, height: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("diary.hour.\(value)")
            .accessibilityAddTraits(active ? .isSelected : [])
            .id(value)
        }
    }

    private var heading: some View {
        HStack(spacing: 6) {
            Button { action(.edit) } label: {
                Text(scene.title.isEmpty ? lang("이 순간에 제목 붙이기", "この瞬間にタイトルを") : scene.title)
                    .font(.system(size: width > 430 ? 26 : min(21, contentWidth * 0.077), weight: .heavy, design: .rounded))
                    .tracking(-0.7).lineLimit(2).minimumScaleFactor(0.78)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            }.accessibilityHint(lang("장면 제목 수정", "タイトルを変更"))
            Text(String(format: "%02d/%02d", position + 1, book.hours.count))
                .font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Theme.muted)
            Button { action(photos.isEmpty ? .edit : .export) } label: {
                Image(systemName: photos.isEmpty ? "pencil" : "square.and.arrow.down")
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.teal)
                    .frame(width: 33, height: 33).background(Theme.paper, in: Circle())
                    .overlay(Circle().stroke(Theme.teal.opacity(0.3))).frame(width: 38, height: 42)
            }.accessibilityLabel(photos.isEmpty ? lang("제목 수정", "タイトルを変更") : lang("이 페이지 저장", "ページを保存"))
                .accessibilityIdentifier("diary.export")
        }
    }

    private var pairSelector: some View {
        HStack {
            Spacer()
            Button { action(.show(hour, pair - 1)) } label: {
                Image(systemName: "chevron.left").frame(width: 40, height: 34)
            }.disabled(pair == 0).accessibilityLabel(lang("이전 페이지", "前のページ"))
                .accessibilityIdentifier("diary.page.previous")
            Text("\(pair + 1) / \(pageCount)").font(.caption.bold().monospacedDigit())
            Button { action(.show(hour, pair + 1)) } label: {
                Image(systemName: "chevron.right").frame(width: 40, height: 34)
            }.disabled(pair >= pageCount - 1).accessibilityLabel(lang("다음 페이지", "次のページ"))
                .accessibilityIdentifier("diary.page.next")
            Spacer()
        }.foregroundStyle(Theme.teal)
    }

    private var noteRow: some View {
        HStack(spacing: 5) {
            Button { action(.note) } label: {
                HStack(spacing: 6) {
                    if notes.isEmpty {
                        Text(lang("이 순간 기억하고 싶은 말은?", "このときのひと言は？"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    } else {
                        Text(lang("한마디 \(notes.count)", "ひと言 \(notes.count)")).font(.caption.bold())
                        if !notesHidden && (book.sharing == nil || notes.contains { $0.person == 0 }) {
                            Text(lang("끌어서 옮겨요", "ドラッグで移動")).font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "pencil")
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("diary.notes")
            if !notes.isEmpty {
                Button { notesHidden.toggle() } label: {
                    Image(systemName: notesHidden ? "eye" : "eye.slash")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(notesHidden ? lang("한마디 표시", "ひと言を表示") : lang("한마디 숨기기", "ひと言を隠す"))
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
                Label(lang("한마디", "ひと言"), systemImage: "pencil").frame(minHeight: 44)
            }.accessibilityIdentifier("diary.note.add")
            Spacer(minLength: 1)
            Button { action(.stickers) } label: {
                Label(lang("스티커", "シール"), systemImage: "face.smiling").frame(minHeight: 44)
            }.accessibilityIdentifier("diary.stickers")
            Spacer(minLength: 1)
            Button { action(.add) } label: {
                HStack(spacing: 4) {
                    if contentWidth >= 225 { Image(systemName: "plus") }
                    Text(book.isSample ? lang("오늘 추가", "今日に追加") : lang("사진 추가", "写真を追加"))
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
                Text(lang("끌어서 붙이기", "ドラッグして貼る"))
                    .font(.footnote).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                if let last = scene.stickers.last {
                    Button { action(.unstick(last.id)) } label: {
                        Image(systemName: "arrow.uturn.backward").frame(width: 42, height: 44)
                    }
                    .accessibilityLabel(lang("마지막 스티커 떼기", "最後のシールをはがす"))
                    .accessibilityIdentifier("sticker.undo")
                }
                Button { action(.stickers) } label: {
                    Label(lang("완료", "完了"), systemImage: "checkmark")
                }.buttonStyle(ActionPill(tint: Theme.teal)).accessibilityIdentifier("sticker.done")
            }
        }
    }
}
