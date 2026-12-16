import SwiftUI

@MainActor final class DiaryStore: ObservableObject {
    @Published private(set) var archive: DiaryArchive
    @Published var savingFailed = false
    @Published private(set) var unreadable = false
    private let disk: DiaryDisk

    init(disk: DiaryDisk = DiaryDisk(url: URL.applicationSupportDirectory.appendingPathComponent("Aimasho/diaries.json"))) {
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
            archive = updated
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
        let people = day.map { archive.bookForCapture(at: $0)?.people ?? [0] } ?? archive.current?.people
        guard let first = incoming.first, let people,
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

    func capture(_ photo: PreparedPhoto, at time: Date, lang: Language) async -> (hour: Int, pair: Int)? {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        let minute = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
        do {
            let source = try await Task.detached(priority: .userInitiated) { try PhotoFiles.write(photo) }.value
            let person = archive.bookForCapture(at: time)?.people.first ?? 0
            return receive([PhotoDraft(source: source, minute: minute, person: person)], on: time, lang: lang)
        } catch {
            savingFailed = true
            return nil
        }
    }
}
