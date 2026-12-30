import SwiftUI

@MainActor final class DiaryStore: ObservableObject {
    @Published private(set) var archive: DiaryArchive
    @Published var savingFailed = false
    @Published private(set) var unreadable = false
    private let disk: DiaryDisk
    private let configuredService: (any DiaryService)?
    private let consentPreferences: UserDefaults?
    @Published private(set) var consentReceipt: DiaryConsentReceipt?

    // All diary traffic, including background refresh and anonymous sign-up,
    // goes through this accessor. Account removal and local credential checks
    // must still work when the user declines updated terms.
    var requiresConsent: Bool {
        configuredService != nil && consentPreferences != nil &&
            consentReceipt?.isCurrent(for: appleAccount?.uid) != true
    }
    var service: (any DiaryService)? { requiresConsent ? nil : configuredService }
    var accountService: FirebaseDiaryService? { configuredService as? FirebaseDiaryService }

    func acceptConsent() {
        guard let consentPreferences, requiresConsent else { return }
        let receipt = DiaryConsentReceipt(appleUID: appleAccount?.uid)
        receipt.save(in: consentPreferences)
        consentReceipt = receipt
    }

    func bindConsent(to uid: String) {
        guard let consentPreferences, var receipt = consentReceipt,
              receipt.isCurrent(for: appleAccount?.uid) else { return }
        receipt.appleUID = uid
        receipt.save(in: consentPreferences)
        consentReceipt = receipt
    }

    func clearConsent() {
        consentPreferences?.removeObject(forKey: DiaryConsentReceipt.key)
        consentReceipt = nil
    }

    let syncDriver = DiarySyncDriver()
    @Published var invitationBookID: UUID?
    private var pendingChecks: [UUID: Date] = [:]
    @Published var appleAccount: AppleAccount? {
        didSet {
            if oldValue != appleAccount {
                loadAvatar()
                loadBlockCache()
            }
        }
    }
    @Published var blockedUsers: [SharedMember] = []
    @Published var deniedDiaryIDs: Set<UUID> = []
    var blockGeneration = 0
    var changingBlocks = false
    @Published var avatars: [Int: DiaryAvatar] = [:]
    @Published var avatarPending = false
    var avatarGeneration = 0
    var avatarWrite: (generation: Int, task: Task<Void, Never>)?
    @Published var accountBusy = false
    @Published var restoringBooks = false
    @Published var indexNeedsRetry = false
    @Published var deletionNotice: DiaryDeletionReceipt?
    var restoreCursor: UUID?
    var needsCredentialCheck = false
    @Published var syncIssues: [UUID: DiaryServiceError] = [:]

    static let showsTestSamples: Bool = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-uiTestDiary") && arguments.contains("-uiTestSamples")
        #else
        return false
        #endif
    }()

    init(disk: DiaryDisk = DiaryDisk(url: URL.applicationSupportDirectory.appendingPathComponent("Aimasho/diaries.json")),
         service: (any DiaryService)? = FirebaseDiaryService.configured(),
         consentPreferences: UserDefaults? = .diaryPreferences) {
        self.configuredService = service
        self.consentPreferences = consentPreferences
        consentReceipt = consentPreferences.flatMap(DiaryConsentReceipt.load)
        self.disk = disk
        do {
            archive = try Self.read(disk) ?? DiaryArchive(books: Self.showsTestSamples ? DiaryBook.samples : [])
        } catch {
            archive = DiaryArchive(books: [])
            unreadable = true
        }
        loadAvatar()
        loadBlockCache()
    }

    private static func read(_ disk: DiaryDisk) throws -> DiaryArchive? {
        guard var saved = try disk.load() else { return nil }
        if !showsTestSamples { saved.keepEditedExamples() }
        CompanionDirectory.remember(saved.joinedFriends)
        return saved
    }

    func reload() {
        do {
            if let saved = try Self.read(disk) {
                let previousUID = avatarOwnerID
                archive = saved
                if previousUID != avatarOwnerID {
                    loadAvatar()
                    loadBlockCache()
                }
                unreadable = false
            }
        } catch { unreadable = true }
    }

    // Pending recipients are only shelf hints for the owner. Resolve names and
    // IDs through existing friendships, never by trusting a display name.
    func rememberPending(id: UUID, uid: String, recipients: [String]) {
        guard avatarOwnerID == uid, let shared = book(id)?.sharing, shared.userID == uid,
              shared.isOwner, !unreadable else { return }
        let now = Date()
        let directory = visibleArchive.invitationDirectory(uid: uid)
        let wanted = Set(recipients).subtracting(shared.people.keys)
        var next: [String: SharedBinding.PendingFriend] = [:]
        for (person, item) in directory where wanted.contains(item.recipient.uid) {
            let key = item.recipient.uid
            let old = shared.pendingInvites?[key]
            let deadline = old.map(\.expiresAt).flatMap { $0 > now ? $0 : nil }
            next[key] = .init(person: person, expiresAt: deadline ?? now.addingTimeInterval(86400))
        }
        pendingChecks[id] = now
        guard next != (shared.pendingInvites ?? [:]) else { return }
        commit { archive in
            guard let index = archive.books.firstIndex(where: { $0.id == id }) else { return }
            archive.books[index].sharing?.pendingInvites = next.isEmpty ? nil : next
        }
    }

    // A decline does not change the diary revision. Refresh a bounded number
    // of cached invitations when the owner is on the home screen.
    func refreshPendingInvites(uid: String) async {
        guard let client = service as? any DiaryInvitationService, uid == avatarOwnerID else { return }
        let targets = archive.books.filter {
            $0.sharing?.pendingInvites != nil && $0.sharing?.userID == uid &&
                $0.sharing?.isOwner == true && !isHiddenByBlock($0)
        }.sorted { (pendingChecks[$0.id] ?? .distantPast) < (pendingChecks[$1.id] ?? .distantPast) }
        for target in targets.prefix(4) {
            guard !Task.isCancelled, uid == avatarOwnerID, sharingAvailable, !accountBusy else { return }
            let id = target.id
            if let last = pendingChecks[id], Date().timeIntervalSince(last) < 25 { continue }
            pendingChecks[id] = Date()
            if let result = try? await client.pending(id: id, uid: uid), !Task.isCancelled,
               target.sharing?.pendingInvites == book(id)?.sharing?.pendingInvites {
                rememberPending(id: id, uid: uid, recipients: result)
            }
        }
    }

    // Keep the last readable archive intact if a write fails.
    @discardableResult
    func commit(_ change: (inout DiaryArchive) -> Void) -> Bool {
        guard !unreadable else { return false }
        var updated = archive
        change(&updated)
        do {
            try disk.save(updated)
            let previous = Set(archive.books.flatMap { $0.photos.map(\.source) })
            let retained = Set(updated.books.flatMap { $0.photos.map(\.source) })
            let changed = updated.books.contains { book in
                book.sharing != nil && book.hasPendingEdits &&
                    archive.books.first(where: { $0.id == book.id }) != book
            }
            let previousUID = avatarOwnerID
            archive = updated
            if previousUID != avatarOwnerID {
                // Removing a guest's last shared album does not sign them out.
                if previousUID != nil, avatarOwnerID == nil, appleAccount == nil {
                    DiaryProfile.cacheAvatar(avatars[0], uid: nil, pending: false)
                }
                loadAvatar(linkGuest: previousUID == nil && appleAccount == nil)
                loadBlockCache()
            }
            if changed { syncDriver.wake(self) }
            previous.subtracting(retained).forEach(PhotoFiles.remove)
            return true
        } catch {
            savingFailed = true
            return false
        }
    }

    @discardableResult
    func update(_ change: (inout DiaryBook) -> Void) -> Bool {
        guard archive.current.map(isHiddenByBlock) != true else { return false }
        return commit { $0.update(change) }
    }

    func editPrivateAlbum(_ id: UUID, title: String, date: Date, people: [Int], place: String? = nil) -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, DiaryPlace.isValid(place),
              let index = archive.books.firstIndex(where: { $0.id == id }) else { return false }
        var book = archive.books[index]
        guard book.changeCompanions(people), let updated = try? book.albumDate(on: date) else { return false }
        book.title = clean
        if let place { book.place = DiaryPlace.normalized(place) }
        book.date = updated
        if book.dayZone == nil { book.dayZone = TimeZone.current.identifier }
        let placeChanged = book.place != archive.books[index].place
        guard commit({ $0.books[index] = book }) else { return false }
        if placeChanged { DiaryAnalytics.shared.record(.placeChanged(shared: false, hasPlace: book.place != nil)) }
        return true
    }

    func deletePrivateAlbum(_ id: UUID) -> Bool {
        guard let book = book(id), book.sharing == nil else { return false }
        return commit { $0.remove(id) }
    }

    /// New files belong to this transaction until the archive has been committed.
    func receive(_ drafts: [PhotoDraft], on day: Date? = nil, lang: Language = .system) -> (hour: Int, pair: Int)? {
        let target = day == nil ? archive.current : day.flatMap { archive.bookForCapture(at: $0) }
        let start = target?.startDay ?? day.map { DiaryTimeline.day(of: $0) }
        let incoming = drafts.map { draft in
            let offset = start.flatMap { start in draft.day.map { DiaryTimeline.days(from: start, to: $0) } }
            return DiaryPhoto(source: draft.source, minute: draft.minute, person: draft.person,
                              place: DiaryPlace.normalized(draft.place), dayOffset: offset == 0 ? nil : offset)
        }
        let people = target?.sharing == nil ? (target?.people ?? (day == nil ? nil : [0])) : [0]
        guard let first = incoming.first, let people, target.map(isHiddenByBlock) != true,
              target?.sharing == nil || (target?.photos.count ?? 0) + incoming.count <= 200,
              incoming.allSatisfy({ people.contains($0.person) && (0..<1440).contains($0.minute)
                  && DiaryTimeline.isValid(dayOffset: $0.dayOffset) && DiaryPlace.isValid($0.place) }),
              commit({ library in
                  if let day { library.ensureDay(at: day, lang: lang) }
                  library.update { $0.add(incoming) }
              }) else {
            let previous = Set(archive.books.flatMap { $0.photos.map(\.source) })
            incoming.filter { !previous.contains($0.source) }.forEach { PhotoFiles.remove($0.source) }
            savingFailed = true
            return nil
        }
        guard let book = archive.current, let destination = book.spread(for: first.id) else { return nil }
        // Count a confirmed import or capture once, even if it created today's diary.
        if !book.isSample { DiaryAnalytics.shared.record(.photoAdded(shared: book.sharing != nil)) }
        return destination
    }

    func capture(_ photo: PreparedPhoto, at time: Date, lang: Language, bookID: UUID? = nil) async -> (hour: Int, pair: Int)? {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        let minute = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
        let day = DiaryTimeline.day(of: time)
        let membership = archive.current?.sharing?.userID
        do {
            let source = try await Task.detached(priority: .userInitiated) { try PhotoFiles.write(photo) }.value
            if let bookID {
                guard let current = archive.current, current.id == bookID, !current.isSample,
                      current.sharing?.userID == membership else {
                    PhotoFiles.remove(source)
                    savingFailed = true
                    return nil
                }
                return receive([PhotoDraft(source: source, minute: minute, person: 0, day: day)])
            }
            let person = archive.bookForCapture(at: time)?.people.first ?? 0
            return receive([PhotoDraft(source: source, minute: minute, person: person)], on: time, lang: lang)
        } catch {
            savingFailed = true
            return nil
        }
    }
}
