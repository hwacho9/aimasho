import SwiftUI

@main
struct AimashoApp: App {
    var body: some Scene {
        #if os(macOS)
        Window("aimasho", id: "diary") {
            DiaryRoot().frame(minWidth: 380, minHeight: 560)
        }
        .defaultSize(width: 1024, height: 830)
        #else
        WindowGroup { DiaryRoot() }
        #endif
    }
}

private enum Panel: String, Identifiable {
    case library, add, note, photo, export, recap, planner, itinerary, settings
    var id: String { rawValue }
}

private struct SaveWarning: ViewModifier {
    let lang: Language
    @ObservedObject var store: DiaryStore
    var active: Bool

    func body(content: Content) -> some View {
        content.alert(lang("저장하지 못했어요", "保存できませんでした"), isPresented: Binding(
            get: { active && store.savingFailed },
            set: { if !$0 { store.savingFailed = false } }
        )) {
            Button(lang("확인", "閉じる"), role: .cancel) {}
        } message: {
            Text(lang("기기의 저장 공간을 확인하고 다시 시도해 주세요.", "端末の空き容量を確認して、もう一度お試しください。"))
        }
    }
}

struct DiaryRoot: View {
    @StateObject private var store: DiaryStore
    @AppStorage("diary.language", store: .diaryPreferences) private var language = Language.system.rawValue
    @State private var selectedHour: Int?
    @State private var pair = 0
    @State private var editing = false
    @State private var panel: Panel?
    @State private var nextPanel: Panel?
    @State private var focused: UUID?
    @State private var changingTitle = false
    @State private var titleDraft = ""
    @State private var feedback: String?

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestDiary") {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            _store = StateObject(wrappedValue: DiaryStore(disk: DiaryDisk(url: tmp.appendingPathComponent("test.json"))))
            return
        }
        #endif
        _store = StateObject(wrappedValue: DiaryStore())
    }

    private var lang: Language { Language(rawValue: language) ?? .system }
    private var current: DiaryBook? { store.archive.current?.localized(lang) }
    private var hour: Int {
        guard let hours = current?.hours else { return 0 }
        if let selectedHour, hours.contains(selectedHour) { return selectedHour }
        return hours.first ?? 0
    }
    private var page: Int {
        min(pair, max(0, ((current?.pictures(at: hour).count ?? 1) - 1) / 2))
    }
    private var canRename: Bool { !titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Group {
            if store.unreadable {
                ContentUnavailableView {
                    Label(lang("일기를 열지 못했어요", "日記を開けませんでした"), systemImage: "book.closed")
                } description: {
                    Text(lang("기존 파일은 덮어쓰지 않았어요.", "元のファイルは変更されていません。"))
                } actions: { Button(lang("다시 시도", "再試行")) { store.reload() } }
            } else if let current {
                BookView(lang: lang, book: current, hour: hour, pair: page, editing: editing, action: handle)
                    .id(current.people.map(lang.name))
            } else {
                ContentUnavailableView {
                    Label(lang("첫 사진 일기", "最初の写真日記"), systemImage: "book.pages")
                } description: {
                    Text(lang("함께한 날을 고르거나 다음 만남을 잡아보세요.", "一緒に過ごした日を選ぶか、次の予定を立てよう。"))
                } actions: {
                    Button(lang("사진첩 열기", "アルバムを開く")) { panel = .library }.buttonStyle(ActionPill())
                    Button(lang("약속 잡기", "予定を立てる")) { panel = .planner }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let feedback {
                Text(feedback).font(.subheadline.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 17).padding(.vertical, 11)
                    .background(Theme.ink.opacity(0.94), in: Capsule()).padding(.bottom, 12)
                    .allowsHitTesting(false)
            }
        }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(2)); feedback = nil } catch {}
        }
        .sheet(item: $panel, onDismiss: {
            if let nextPanel {
                self.nextPanel = nil
                panel = nextPanel
            }
        }) { item in
            sheet(for: item)
                .modifier(SaveWarning(lang: lang, store: store, active: true))
                .environment(\.locale, lang.locale)
                .tint(Theme.teal)
                .preferredColorScheme(.light)
        }
        .alert(lang("장면 제목", "シーンのタイトル"), isPresented: $changingTitle) {
            TextField(lang("제목", "タイトル"), text: $titleDraft)
            Button(lang("취소", "キャンセル"), role: .cancel) {}
            Button(lang("저장", "保存")) {
                let title = String(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
                editScene { $0.title = title; $0.japanese = nil }
            }.disabled(!canRename)
        }
        .modifier(SaveWarning(lang: lang, store: store, active: panel == nil))
        .environment(\.locale, lang.locale)
        .tint(Theme.teal)
        .preferredColorScheme(.light)
    }

    private func transition(to destination: Panel? = nil) {
        nextPanel = destination
        panel = nil
    }

    private func open(_ id: UUID) {
        if store.commit({ $0.activeID = id }) {
            selectedHour = nil; pair = 0; editing = false
            transition()
        }
    }

    @discardableResult
    private func create(title: String, date: Date, people: [Int], plan: MeetupPlan? = nil) -> Bool {
        let book = DiaryBook(title: title, date: date, people: people, plan: plan)
        let success = store.commit { $0.insert(book) }
        if success {
            selectedHour = nil; pair = 0; editing = false
            transition(to: .add)
        }
        return success
    }

    @ViewBuilder private func sheet(for item: Panel) -> some View {
        switch item {
        case .settings:
            SettingsSheet(lang: lang) { language = (lang == .ko ? Language.ja : .ko).rawValue }
        case .library:
            LibraryView(lang: lang, books: store.archive.books.map { $0.localized(lang) },
                        activeID: store.archive.activeID, open: open,
                        create: { _ = create(title: $0, date: $1, people: $2) },
                        delete: { id in
                            if store.commit({ $0.remove(id) }) { selectedHour = nil; pair = 0; editing = false }
                        })
                .diarySheet()
        case .planner:
            PlannerView(lang: lang, people: current?.people ?? [0, 1, 2]) { plan in
                guard let meeting = plan.meeting else { return false }
                return create(title: plan.title, date: meeting, people: plan.attendees, plan: plan)
            }
        default:
            if let book = current {
                activeSheet(item, book: book)
            }
        }
    }

    @ViewBuilder private func activeSheet(_ item: Panel, book: DiaryBook) -> some View {
        switch item {
        case .itinerary:
            if let plan = book.plan { PlanSummaryView(plan: plan, lang: lang) }
        case .add:
            PhotoInputView(lang: lang, people: book.people,
                           defaultMinute: book.pictures(at: hour).first?.minute ?? (book.startMinute / 60 == hour ? book.startMinute : hour * 60)) { drafts in
                if let destination = store.receive(drafts) {
                    selectedHour = destination.0; pair = destination.1
                    feedback = lang("사진 \(drafts.count)장을 시간순으로 넣었어요", "写真を\(drafts.count)枚追加しました")
                    transition()
                }
            }
        case .recap:
            RecapView(lang: lang, book: book, onPick: { id in store.update { $0.pick(id) } },
                      onNext: { transition(to: .planner) })
        case .export:
            PageExportView(lang: lang, book: book, hour: hour, photos: Array(book.pictures(at: hour).dropFirst(page * 2).prefix(2)))
        case .note:
            NoteSheet(lang: lang, people: book.people, notes: book.scene(at: hour).notes, save: { note in
                if editScene({ $0.notes.append(note) }) { transition() }
            }, remove: { id in editScene { $0.notes.removeAll { $0.id == id } } })
        case .photo:
            if let photo = book.photos.first(where: { $0.id == focused }) {
                DetailSheet(lang: lang, photo: photo, pick: {
                    if photo.isPick { transition(to: .recap) }
                    else if store.update({ $0.pick(photo.id) }) {
                        feedback = lang("대표 사진을 바꿨어요", "代表写真を変更しました")
                        transition()
                    }
                }, remove: {
                    guard store.update({ $0.remove(photo.id) }) else { return }
                    pair = page
                    transition()
                })
            }
        default: EmptyView()
        }
    }

    @discardableResult private func editScene(_ change: (inout DiaryScene) -> Void) -> Bool {
        let slot = hour
        return store.update { $0.edit(slot, change) }
    }

    private func handle(_ action: DiaryAction) {
        switch action {
        case .library: panel = .library
        case .planner: panel = .planner
        case .itinerary: panel = .itinerary
        case .recap: panel = .recap
        case .settings: panel = .settings
        case .note: panel = .note
        case .add: panel = .add
        case .export: panel = .export
        case .edit:
            titleDraft = current?.scene(at: hour).title ?? ""
            changingTitle = true
        case .photo(let id): focused = id; panel = .photo
        case .pick(let id):
            if store.update({ $0.pick(id) }) { feedback = lang("대표 사진을 바꿨어요", "代表写真を変更しました") }
        case .show(let key, let page):
            withAnimation(.easeOut(duration: 0.16)) {
                selectedHour = key; pair = page; editing = false
            }
        case .stickers: editing.toggle()
        case .stick(let kind):
            editScene { scene in
                let points = [(0.46, 0.82), (0.69, 0.23), (0.2, 0.58), (0.81, 0.7), (0.23, 0.2), (0.52, 0.52)]
                let point = points[scene.stickers.count % points.count]
                scene.stickers.append(DiarySticker(kind: kind, x: point.0, y: point.1))
            }
        case .move(let sticker):
            editScene { scene in
                if let i = scene.stickers.firstIndex(where: { $0.id == sticker.id }) { scene.stickers[i] = sticker }
            }
        case .unstick(let id): editScene { $0.stickers.removeAll { $0.id == id } }
        }
    }
}
