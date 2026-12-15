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

    func receive(_ drafts: [PhotoDraft]) -> (Int, Int)? {
        let incoming = drafts.map { DiaryPhoto(source: $0.source, minute: $0.minute, person: $0.person) }
        guard let first = incoming.first, let book = archive.current,
              incoming.allSatisfy({ book.people.contains($0.person) && (0..<1440).contains($0.minute) }),
              update({ $0.add(incoming) }) else {
            incoming.forEach { PhotoFiles.remove($0.source) }
            return nil
        }
        let hour = first.minute / 60
        let index = archive.current?.pictures(at: hour).firstIndex { $0.id == first.id } ?? 0
        return (hour, index / 2)
    }
}
