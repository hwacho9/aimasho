import SwiftUI

@MainActor final class DiaryStore: ObservableObject {
    @Published private(set) var archive: DiaryArchive
    @Published var savingFailed = false
    @Published private(set) var unreadable = false
    private let disk: DiaryDisk
    let service: (any DiaryService)?
    let syncDriver = DiarySyncDriver()
    @Published var appleAccount: AppleAccount?
    @Published var accountBusy = false
    @Published var indexNeedsRetry = false
    var restoreCursor: UUID?
    var needsCredentialCheck = false
    @Published var syncIssues: [UUID: DiaryServiceError] = [:]

    init(disk: DiaryDisk = DiaryDisk(url: URL.applicationSupportDirectory.appendingPathComponent("Aimasho/diaries.json")),
         service: (any DiaryService)? = FirebaseDiaryService.configured()) {
        self.service = service
        self.disk = disk
        do {
            archive = try disk.load() ?? DiaryArchive(books: DiaryBook.samples)
        } catch {
            archive = DiaryArchive(books: [])
            unreadable = true
        }
    }

    func reload() {
        do {
            if let saved = try disk.load() {
                archive = saved
                unreadable = false
            }
        } catch { unreadable = true }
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
            archive = updated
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
        commit { $0.update(change) }
    }

    /// New files belong to this transaction until the archive has been committed.
    func receive(_ drafts: [PhotoDraft], on day: Date? = nil, lang: Language = .system) -> (hour: Int, pair: Int)? {
        let incoming = drafts.map { DiaryPhoto(source: $0.source, minute: $0.minute, person: $0.person) }
        let target = day == nil ? archive.current : day.flatMap { archive.bookForCapture(at: $0) }
        let people = target?.sharing == nil ? (target?.people ?? (day == nil ? nil : [0])) : [0]
        guard let first = incoming.first, let people,
              target?.sharing == nil || (target?.photos.count ?? 0) + incoming.count <= 200,
              incoming.allSatisfy({ people.contains($0.person) && (0..<1440).contains($0.minute) }),
              commit({ library in
                  if let day { library.ensureDay(at: day, lang: lang) }
                  library.update { $0.add(incoming) }
              }) else {
            let previous = Set(archive.books.flatMap { $0.photos.map(\.source) })
            incoming.filter { !previous.contains($0.source) }.forEach { PhotoFiles.remove($0.source) }
            savingFailed = true
            return nil
        }
        return archive.current?.spread(for: first.id)
    }

    func capture(_ photo: PreparedPhoto, at time: Date, lang: Language, sharedID: UUID? = nil) async -> (hour: Int, pair: Int)? {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        let minute = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
        do {
            let source = try await Task.detached(priority: .userInitiated) { try PhotoFiles.write(photo) }.value
            if let sharedID {
                guard archive.current?.id == sharedID, archive.current?.sharing != nil else {
                    PhotoFiles.remove(source)
                    savingFailed = true
                    return nil
                }
                return receive([PhotoDraft(source: source, minute: minute, person: 0)])
            }
            let person = archive.bookForCapture(at: time)?.people.first ?? 0
            return receive([PhotoDraft(source: source, minute: minute, person: person)], on: time, lang: lang)
        } catch {
            savingFailed = true
            return nil
        }
    }
}
