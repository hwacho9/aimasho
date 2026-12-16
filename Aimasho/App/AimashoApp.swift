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
    case library, newBook, companions, add, today, note, photo, export, recap, stationery, settings
    var id: String { rawValue }
}

private struct SaveWarning: ViewModifier {
    let lang: Language
    @ObservedObject var store: DiaryStore
    var active: Bool
    var retry: (() -> Void)? = nil
    var cancel: (() -> Void)? = nil

    func body(content: Content) -> some View {
        content.alert(lang("저장하지 못했어요", "保存できませんでした"), isPresented: Binding(
            get: { active && store.savingFailed },
            set: { if !$0 { store.savingFailed = false } }
        )) {
            if let retry {
                Button(lang("다시 저장", "保存を再試行"), action: retry)
                Button(lang("사진 버리기", "写真を破棄"), role: .destructive) { cancel?() }
            } else {
                Button(lang("확인", "閉じる"), role: .cancel) {}
            }
        } message: {
            Text(lang("기기의 저장 공간을 확인하고 다시 시도해 주세요.", "端末の空き容量を確認して、もう一度お試しください。"))
        }
    }
}

struct DiaryRoot: View {
    @StateObject private var store: DiaryStore
    @AppStorage("diary.language", store: .diaryPreferences) private var language = Language.system.rawValue
    @AppStorage("diary.contactsRevision", store: .diaryPreferences) private var contactsRevision = 0
    @State private var group: CompanionGroup?
    @State private var selectedHour: Int?
    @State private var pair = 0
    @State private var editing = false
    @State private var showingDiary = false
    @State private var newBookDay = Date()
    @State private var panel: Panel?
    @State private var nextPanel: Panel?
    @State private var camera = false
    @State private var cameraAfterDismiss = false
    @State private var waitingForCameraDismissal = false
    @State private var importingDay = Date()
    @State private var pendingShot: (photo: PreparedPhoto, time: Date)?
    @State private var writingShot = false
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
    private var canRename: Bool {
        !titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || current?.scene(at: hour).title.isEmpty == false
    }

    var body: some View {
        Group {
            if store.unreadable {
                ContentUnavailableView {
                    Label(lang("일기를 열지 못했어요", "日記を開けませんでした"), systemImage: "book.closed")
                } description: {
                    Text(lang("기존 파일은 덮어쓰지 않았어요.", "元のファイルは変更されていません。"))
                } actions: { Button(lang("다시 시도", "再試行")) { store.reload() } }
            } else {
                NavigationStack {
                    DiaryHome(lang: lang, archive: store.archive, open: open, newBook: { date in
                        newBookDay = date
                        panel = .newBook
                    }, capture: startCapture, importToday: beginTodayImport,
                    library: { selected in
                        group = selected
                        panel = .library
                    }, settings: { panel = .settings })
                    .navigationDestination(isPresented: $showingDiary) {
                        if let current {
                            BookView(lang: lang, book: current, hour: hour, pair: page, editing: editing, action: handle)
                                .id([current.id.uuidString, String(contactsRevision)] + current.people.map(lang.name))
                                .navigationBarBackButtonHidden()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .disabled(writingShot)
        .overlay { if writingShot && !camera { ProgressView() } }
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
            if cameraAfterDismiss {
                cameraAfterDismiss = false
                startCapture()
            } else if let nextPanel {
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
        #if os(iOS)
        .fullScreenCover(isPresented: $camera, onDismiss: {
            waitingForCameraDismissal = false
            if nextPanel == .today {
                nextPanel = nil
                beginTodayImport()
            }
        }) {
            QuickCameraView(lang: lang, onShot: { photo, time in
                pendingShot = (photo, time)
                saveShot()
            }, onLibrary: {
                nextPanel = .today
                camera = false
            }, onClose: { camera = false })
            .overlay { if writingShot { ProgressView().tint(.white) } }
            .environment(\.locale, lang.locale)
        }
        #endif
        .alert(lang("장면 제목", "シーンのタイトル"), isPresented: $changingTitle) {
            TextField(lang("제목", "タイトル"), text: $titleDraft)
            Button(lang("취소", "キャンセル"), role: .cancel) {}
            Button(lang("저장", "保存")) {
                let title = String(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
                editScene { $0.title = title; $0.japanese = nil }
            }.disabled(!canRename)
        }
        .modifier(SaveWarning(lang: lang, store: store, active: panel == nil && !camera && !waitingForCameraDismissal,
                              retry: pendingShot == nil ? nil : saveShot, cancel: { pendingShot = nil }))
        .environment(\.locale, lang.locale)
        .tint(Theme.teal)
        .preferredColorScheme(.light)
    }

    private func transition(to destination: Panel? = nil) {
        nextPanel = destination
        panel = nil
    }

    private func open(_ id: UUID) {
        guard store.archive.books.contains(where: { $0.id == id }) else { return }
        if store.archive.activeID == id || store.commit({ $0.activeID = id }) {
            selectedHour = nil; pair = 0; editing = false
            showingDiary = true
            transition()
        }
    }

    private func create(title: String, date: Date, people: [Int]) {
        if store.commit({ $0.insert(DiaryBook(title: title, date: date, people: people, dayZone: TimeZone.current.identifier)) }) {
            selectedHour = nil; pair = 0; editing = false
            showingDiary = true
            transition(to: .add)
        }
    }

    private func startCapture() {
        #if os(iOS)
        waitingForCameraDismissal = true
        camera = true
        #else
        beginTodayImport()
        #endif
    }

    private func beginTodayImport() {
        importingDay = .now
        panel = .today
    }

    private func saveShot() {
        guard let shot = pendingShot, !writingShot else { return }
        writingShot = true
        Task {
            if let destination = await store.capture(shot.photo, at: shot.time, lang: lang) {
                selectedHour = destination.hour
                pair = destination.pair
                editing = false
                showingDiary = true
                pendingShot = nil
                feedback = lang("오늘 일기에 한 장 붙였어요", "今日の日記に一枚貼りました")
            }
            writingShot = false
            camera = false
        }
    }

    private func importPhotos(_ drafts: [PhotoDraft], on day: Date? = nil) {
        if let destination = store.receive(drafts, on: day, lang: lang) {
            selectedHour = destination.hour
            pair = destination.pair
            editing = false
            showingDiary = true
            feedback = lang("사진 \(drafts.count)장을 시간순으로 넣었어요", "写真を\(drafts.count)枚追加しました")
            transition()
        }
    }

    private func editBook(_ id: UUID, title: String, date: Date, people: [Int]) -> Bool {
        guard var book = store.archive.books.first(where: { $0.id == id }),
              book.changeCompanions(people) else { return false }
        book.title = title
        if book.calendarDate() != date {
            book.date = date
            book.dayZone = TimeZone.current.identifier
        }
        return store.commit { library in
            if let index = library.books.firstIndex(where: { $0.id == id }) { library.books[index] = book }
        }
    }

    @ViewBuilder private func sheet(for item: Panel) -> some View {
        switch item {
        case .newBook, .companions:
            NavigationStack {
                LibraryEditor(lang: lang, book: item == .companions ? current : nil, day: newBookDay,
                              create: create, edit: editBook)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(lang("취소", "キャンセル")) { transition() }
                                .accessibilityIdentifier("home.cancelNew")
                        }
                    }
            }
            .diarySheet()
        case .settings:
            SettingsSheet(lang: lang) { language = (lang == .ko ? Language.ja : .ko).rawValue }
        case .library:
            LibraryView(lang: lang, books: store.archive.books.map { $0.localized(lang) },
                        activeID: store.archive.activeID, group: $group, open: open,
                        create: create,
                        delete: { id in
                            let deletingOpenBook = current?.id == id
                            if store.commit({ $0.remove(id) }), deletingOpenBook {
                                showingDiary = false
                                selectedHour = nil; pair = 0; editing = false
                            }
                        }, capture: {
                            cameraAfterDismiss = true
                            transition()
                        }, edit: editBook)
                .diarySheet()
        case .today:
            let destination = store.archive.bookForCapture(at: importingDay)
            let clock = Calendar.current.dateComponents([.hour, .minute], from: importingDay)
            PhotoInputView(lang: lang, people: destination?.people ?? [0],
                           defaultMinute: (clock.hour ?? 0) * 60 + (clock.minute ?? 0),
                           destination: destination?.title ?? lang("오늘 일기", "今日の日記")) { drafts in
                importPhotos(drafts, on: importingDay)
            }
        default:
            if let book = current {
                activeSheet(item, book: book)
            }
        }
    }

    @ViewBuilder private func activeSheet(_ item: Panel, book: DiaryBook) -> some View {
        switch item {
        case .stationery:
            StationeryView(lang: lang, book: book) { style in
                if store.update({ $0.paperID = style.rawValue }) { transition() }
            }
        case .add:
            let fallback = book.startMinute / 60 == hour ? book.startMinute : hour * 60
            PhotoInputView(lang: lang, people: book.people,
                           defaultMinute: book.pictures(at: hour).first?.minute ?? fallback,
                           destination: book.title) { drafts in importPhotos(drafts) }
        case .recap:
            RecapView(lang: lang, book: book, onPick: { id in store.update { $0.pick(id) } })
        case .export:
            PageExportView(lang: lang, book: book, hour: hour, photos: Array(book.pictures(at: hour).dropFirst(page * 2).prefix(2)))
        case .note:
            NoteSheet(lang: lang, people: book.people, notes: book.scene(at: hour).notes, save: { note in
                if editScene({ scene in
                    if let index = scene.notes.firstIndex(where: { $0.id == note.id }) {
                        scene.notes[index] = note
                    } else {
                        scene.notes.append(note)
                    }
                }) { transition() }
            }, remove: { id in editScene { $0.notes.removeAll { $0.id == id } } })
        case .photo:
            if let photo = book.photos.first(where: { $0.id == focused }) {
                DetailSheet(lang: lang, photo: photo, pick: {
                    if toggleStar(photo.id) { transition() }
                }, retime: { minute in
                    guard store.update({ $0.retime(photo.id, minute: minute) }),
                          let destination = current?.spread(for: photo.id) else { return }
                    selectedHour = destination.hour
                    pair = destination.pair
                    transition()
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

    @discardableResult private func toggleStar(_ id: UUID) -> Bool {
        guard let photo = current?.photos.first(where: { $0.id == id }),
              store.update({ $0.pick(id) }) else { return false }
        feedback = photo.isPick ? lang("별표를 뗐어요", "星を外しました") : lang("별표를 붙였어요", "星をつけました")
        return true
    }

    private func handle(_ action: DiaryAction) {
        switch action {
        case .home:
            group = nil
            editing = false
            feedback = nil
            showingDiary = false
        case .library:
            if let current, group?.matches(current) != true { group = nil }
            panel = .library
        case .companions: panel = .companions
        case .capture: startCapture()
        case .stationery: panel = .stationery
        case .recap: panel = .recap
        case .settings: panel = .settings
        case .note: panel = .note
        case .add:
            if current?.isSample == true { beginTodayImport() }
            else { panel = .add }
        case .export: panel = .export
        case .edit:
            titleDraft = current?.scene(at: hour).title ?? ""
            changingTitle = true
        case .photo(let id): focused = id; panel = .photo
        case .pick(let id): toggleStar(id)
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
