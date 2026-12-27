import Foundation

private extension DiaryBook {
    var albumPeople: [Int] { people + (sharing?.pendingPeople ?? []) }
}

/// A friend's shelf includes every outing with them. A group is an exact set of companions.
struct CompanionGroup: Hashable, Identifiable {
    let people: [Int]
    var id: String { people.map(String.init).joined(separator: "-") }

    init(_ people: [Int]) {
        self.people = Set(people.filter { $0 > 0 }).sorted()
    }

    func matches(_ book: DiaryBook) -> Bool {
        guard !book.isSample, let first = people.first else { return false }
        if people.count == 1 { return book.albumPeople.contains(first) }
        return self == CompanionGroup(book.albumPeople)
    }
}

struct CompanionShelf: Identifiable {
    let group: CompanionGroup
    let books: [DiaryBook]
    var id: String { group.id }

    static func shelves(books: [DiaryBook], pinned: Set<String>, knownPeople: Set<Int> = []) -> [CompanionShelf] {
        var grouped: [CompanionGroup: [DiaryBook]] = [:]
        for key in pinned {
            let group = CompanionGroup(key.split(separator: "-").compactMap { Int($0) })
            if !group.people.isEmpty, group.id == key, knownPeople.isSuperset(of: group.people) {
                grouped[group] = []
            }
        }
        let ordered = books.filter { !$0.isSample }.sorted { $0.calendarDate() > $1.calendarDate() }
        for book in ordered {
            let group = CompanionGroup(book.albumPeople)
            for person in group.people {
                grouped[CompanionGroup([person]), default: []].append(book)
            }
            if group.people.count > 1 {
                grouped[group, default: []].append(book)
            }
        }
        return grouped.map { CompanionShelf(group: $0.key, books: $0.value) }.sorted { lhs, rhs in
            let leftPinned = pinned.contains(lhs.id)
            if leftPinned != pinned.contains(rhs.id) { return leftPinned }
            if lhs.books.count != rhs.books.count { return lhs.books.count > rhs.books.count }
            let leftDate = lhs.books.first?.calendarDate() ?? .distantPast
            let rightDate = rhs.books.first?.calendarDate() ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.id < rhs.id
        }
    }
}

/// The calendar counts the user's entries only. Examples stay on the all-books shelf.
struct LibraryIndex {
    let books: [DiaryBook]
    let samples: [DiaryBook]
    let byDay: [Date: [DiaryBook]]
    let dates: [Date]
    let leadingBlanks: Int

    init(books: [DiaryBook], month: Date? = nil, day: Date? = nil, query: String = "",
         friend: Int = 0, group: CompanionGroup? = nil, calendar: Calendar = Calendar(identifier: .gregorian)) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = books.filter { book in
            guard friend == 0 || book.albumPeople.contains(friend) else { return false }
            if let group, !group.matches(book) { return false }
            if let month, !calendar.isDate(book.calendarDate(in: calendar), equalTo: month, toGranularity: .month) { return false }
            return text.isEmpty || book.title.localizedCaseInsensitiveContains(text)
                || book.displayPlace?.localizedStandardContains(text) == true
                || book.photos.contains { $0.place?.localizedStandardContains(text) == true }
                || book.scenes.values.contains { scene in
                    scene.title.localizedCaseInsensitiveContains(text)
                        || scene.pagePlaces?.values.contains { $0.localizedStandardContains(text) } == true
                        || scene.notes.contains { $0.body.localizedCaseInsensitiveContains(text) }
                }
        }.sorted { $0.calendarDate(in: calendar) > $1.calendarDate(in: calendar) }

        let personal = matching.filter { !$0.isSample }
        if let month, let interval = calendar.dateInterval(of: .month, for: month),
           let days = calendar.range(of: .day, in: .month, for: month) {
            dates = days.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: interval.start) }
            leadingBlanks = calendar.component(.weekday, from: interval.start) - 1
            let grouped = Dictionary(grouping: personal) { calendar.startOfDay(for: $0.calendarDate(in: calendar)) }
            byDay = grouped
            self.books = day.map { grouped[calendar.startOfDay(for: $0)] ?? [] } ?? personal
            samples = []
        } else {
            dates = []
            leadingBlanks = 0
            byDay = [:]
            self.books = personal
            samples = matching.filter(\.isSample)
        }
    }
}

extension DiaryBook {
    var displayPlace: String? { DiaryPlace.normalized(place) }

    var creditedPeople: Set<Int> {
        var ids = Set(photos.map(\.person))
        for scene in scenes.values { ids.formUnion(scene.notes.map(\.person)) }
        return ids
    }

    @discardableResult
    mutating func changeCompanions(_ people: [Int]) -> Bool {
        let members = [0] + CompanionGroup(people).people
        guard !isSample, sharing == nil, creditedPeople.isSubset(of: members) else { return false }
        self.people = members
        return true
    }

    var libraryCover: String? {
        (photos.first { $0.isPick } ?? photos.first)?.source
    }
}

struct DiaryHomeIndex {
    let today: DiaryBook?
    let recent: [DiaryBook]
    let examples: [DiaryBook]
    let memory: DiaryBook?

    init(archive: DiaryArchive, now: Date, calendar: Calendar = .current) {
        let library = LibraryIndex(books: archive.books, calendar: calendar)
        today = archive.bookForCapture(at: now, calendar: calendar)
        recent = Array(library.books.prefix(6))
        examples = library.samples

        let start = calendar.startOfDay(for: now)
        let past = library.books.filter { !$0.photos.isEmpty && $0.calendarDate(in: calendar) < start }
        let stamp = calendar.dateComponents([.month, .day], from: now)
        let anniversaries = past.filter {
            calendar.dateComponents([.month, .day], from: $0.calendarDate(in: calendar)) == stamp
        }
        let candidates = anniversaries.isEmpty ? past : anniversaries
        let visible = Set(recent.map(\.id))
        let older = candidates.filter { !visible.contains($0.id) }
        let pool = older.isEmpty ? candidates : older

        // Rotate on local calendar days, including leap days and changes of UTC offset.
        let day = calendar.ordinality(of: .day, in: .era, for: start) ?? 0
        memory = pool.isEmpty ? nil : pool[day % pool.count]
    }
}
