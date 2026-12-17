import SwiftUI
#if os(iOS)
import AuthenticationServices
#endif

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
    case sharing, members, library, newBook, companions, add, today, note, photo, export, recap, stationery, settings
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var sharePeople: [Int] = []
    @State private var incomingInvite: String?
    @State private var queuedInvite: String?
    @State private var cameraSharedID: UUID?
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
    @State private var focusedNote: UUID?
    @State private var noteHour = 0
    @State private var notePage = 0
    @State private var changingTitle = false
    @State private var titleDraft = ""
    @State private var feedback: String?

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestDiary") {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let emulator = ProcessInfo.processInfo.environment["AIMASHO_EMULATOR_HOST"] == "127.0.0.1"
            let disk = DiaryDisk(url: tmp.appendingPathComponent("test.json"))
            _store = StateObject(wrappedValue: DiaryStore(disk: disk, service: emulator ? FirebaseDiaryService.forTestingEmulator() : nil))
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
        min(pair, max(0, (current?.pageCount(at: hour) ?? 1) - 1))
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
                    DiaryHome(lang: lang, archive: store.visibleArchive, open: open, newBook: { date in
                        newBookDay = date
                        panel = .newBook
                    }, capture: startCapture, importToday: beginTodayImport,
                    library: { selected in
                        group = selected
                        panel = .library
                    }, settings: { panel = .settings }, sharing: {
                        sharePeople = []
                        incomingInvite = nil
                        panel = .sharing
                    })
                    .navigationDestination(isPresented: $showingDiary) {
                        if let current {
                            BookView(lang: lang, book: current, hour: hour, pair: page, editing: editing,
                                     syncIssue: store.sharingAvailable ? store.syncIssues[current.id] : .notConfigured,
                                     action: handle)
                                .id([current.id.uuidString, String(contactsRevision)] + current.people.map(lang.name))
                                .navigationBarBackButtonHidden()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onOpenURL { url in
            guard let token = DiaryLink.token(from: url.absoluteString) else { return }
            queuedInvite = DiaryLink.url(token: token).absoluteString
            presentQueuedInvite()
        }
        .onChange(of: scenePhase, initial: true) { _, _ in observeSharing() }
        .onChange(of: store.appleAccount) { old, new in
            if old != nil && new == nil { showingDiary = false }
            if new?.needsLogin == true && current?.sharing != nil {
                showingDiary = false
                if panel != .settings { panel = nil }
            }
            observeSharing()
        }
        .onChange(of: sharedFocus) { _, _ in observeSharing() }
        .onDisappear { store.syncDriver.observe(store, foreground: false, focus: nil) }
        .onChange(of: current?.photos.map(\.id)) { _, ids in
            if panel == .photo, let focused, ids?.contains(focused) != true { transition() }
        }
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
            } else { presentQueuedInvite() }
        }) { item in
            sheet(for: item)
                .modifier(SaveWarning(lang: lang, store: store, active: true))
                .environment(\.locale, lang.locale)
                .tint(Theme.teal)
                .preferredColorScheme(.light)
        }
        #if os(iOS)
        .task(id: scenePhase) {
            if scenePhase == .active { await store.checkAppleCredential() }
        }
        .onChange(of: store.accountBusy) { _, busy in
            if !busy && store.needsCredentialCheck {
                Task { await store.checkAppleCredential() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
            Task { await store.checkAppleCredential() }
        }
        .fullScreenCover(isPresented: $camera, onDismiss: {
            waitingForCameraDismissal = false
            if nextPanel == .today {
                nextPanel = nil
                if cameraSharedID != nil { panel = .add } else { beginTodayImport() }
            } else { presentQueuedInvite() }
        }) {
            QuickCameraView(lang: lang, sharedTitle: cameraSharedID.flatMap { store.book($0)?.title }, onShot: { photo, time in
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

    private var sharedFocus: UUID? {
        guard showingDiary || panel == .sharing, current?.sharing != nil else { return nil }
        return current?.id
    }

    private func observeSharing() {
        store.syncDriver.observe(store, foreground: scenePhase == .active, focus: sharedFocus)
    }

    // Keep a pending link until an active editor or camera finishes, without losing its draft.
    private func presentQueuedInvite() {
        guard let queuedInvite, panel == nil, !camera, pendingShot == nil, !writingShot else { return }
        incomingInvite = queuedInvite
        self.queuedInvite = nil
        sharePeople = []
        panel = .sharing
    }

    private func transition(to destination: Panel? = nil) {
        nextPanel = destination
        panel = nil
    }

    private func open(_ id: UUID) {
        guard store.visibleArchive.books.contains(where: { $0.id == id }) else { return }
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

    private func startCapture() { launchCamera(sharedID: nil) }

    private func launchCamera(sharedID: UUID?) {
        cameraSharedID = sharedID
        #if os(iOS)
        waitingForCameraDismissal = true
        camera = true
        #else
        if sharedID != nil { panel = .add } else { beginTodayImport() }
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
            if let destination = await store.capture(shot.photo, at: shot.time, lang: lang, sharedID: cameraSharedID) {
                selectedHour = destination.hour
                pair = destination.pair
                editing = false
                showingDiary = true
                pendingShot = nil
                feedback = cameraSharedID == nil ? lang("오늘 일기에 한 장 붙였어요", "今日の日記に一枚貼りました")
                    : lang("함께 쓰는 일기에 붙였어요", "みんなの日記に貼りました")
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
        case .sharing, .members:
            SharingView(lang: lang, store: store, bookID: item == .members ? current?.id : nil,
                        incoming: item == .members ? nil : incomingInvite, initialPeople: sharePeople,
                        open: { id in
                            if showingDiary && current?.id == id && item == .members { transition() }
                            else { open(id) }
                        })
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
            SettingsSheet(store: store, lang: lang) { language = (lang == .ko ? Language.ja : .ko).rawValue }
        case .library:
            LibraryView(lang: lang, books: store.visibleArchive.books.map { $0.localized(lang) },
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
                        }, edit: editBook, shareWithGroup: { group in
                            sharePeople = group.people
                            incomingInvite = nil
                            transition(to: .sharing)
                        })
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
            PhotoInputView(lang: lang, people: book.sharing == nil ? book.people : [0],
                           defaultMinute: book.pictures(at: hour).first?.minute ?? fallback,
                           destination: book.title,
                           remainingSharedSlots: book.sharing == nil ? nil : max(0, 200 - book.photos.count)) { drafts in importPhotos(drafts) }
        case .recap:
            RecapView(lang: lang, book: book, onPick: { id in store.update { $0.pick(id) } })
        case .export:
            PageExportView(lang: lang, book: book, hour: hour, page: page)
        case .note:
            NoteSheet(lang: lang, people: book.sharing == nil ? book.people : [0],
                      notes: book.pageNotes(at: noteHour, page: notePage), shared: book.sharing != nil,
                      initialNote: focusedNote, canAdd: book.sharing == nil || book.scene(at: noteHour).notes.count < 32,
                      save: { note in
                if store.update({ diary in
                    diary.edit(noteHour) { scene in
                        if let i = scene.notes.firstIndex(where: { $0.id == note.id }) {
                            guard diaryOwnerAllowed(scene.notes[i], in: book) else { return }
                            scene.notes[i].body = note.body
                            scene.notes[i].person = note.person
                            scene.notes[i].japanese = nil
                        } else {
                            var placed = note
                            placed.page = notePage
                            scene.notes.append(placed)
                        }
                    }
                }) { selectedHour = noteHour; pair = notePage; transition() }
            }, remove: { id in
                store.update { diary in
                    diary.edit(noteHour) { scene in
                        scene.notes.removeAll { $0.id == id && diaryOwnerAllowed($0, in: book) }
                    }
                }
            })
        case .photo:
            if let photo = book.photos.first(where: { $0.id == focused }) {
                DetailSheet(lang: lang, photo: photo, shared: book.sharing != nil, pick: {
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

    private func diaryOwnerAllowed(_ note: DiaryNote, in book: DiaryBook) -> Bool {
        book.sharing == nil || note.person == 0
    }

    private func openNotes(_ id: UUID? = nil) {
        focusedNote = id
        notePage = page
        noteHour = hour
        panel = .note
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
        case .companions:
            sharePeople = []
            panel = current?.sharing == nil ? .companions : .members
        case .capture:
            if let current, current.sharing != nil, current.photos.count >= 200 {
                feedback = lang("한 일기에 사진을 200장까지 넣을 수 있어요.", "一冊に写真を200枚まで追加できます。")
            } else { launchCamera(sharedID: sharedFocus) }
        case .stationery: panel = .stationery
        case .recap: panel = .recap
        case .settings: panel = .settings
        case .note: openNotes()
        case .editNote(let id): openNotes(id)
        case .moveNote(let note):
            guard let book = current, let x = note.x, let y = note.y else { return }
            let destination = page
            editScene { scene in
                guard let i = scene.notes.firstIndex(where: { $0.id == note.id }),
                      diaryOwnerAllowed(scene.notes[i], in: book) else { return }
                scene.notes[i].move(x: x, y: y, page: destination)
            }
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
            if let current, current.sharing != nil, current.scene(at: hour).stickers.count >= 32 {
                feedback = lang("한 시간에 스티커를 32개까지 붙일 수 있어요.", "1時間にシールを32枚まで貼れます。")
                return
            }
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
