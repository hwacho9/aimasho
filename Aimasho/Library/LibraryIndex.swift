import Foundation

/// The calendar counts the user's entries only. Examples stay on the all-books shelf.
struct LibraryIndex {
    let books: [DiaryBook]
    let samples: [DiaryBook]
    let byDay: [Date: [DiaryBook]]
    let dates: [Date]
    let leadingBlanks: Int

    init(books: [DiaryBook], month: Date? = nil, day: Date? = nil, query: String = "",
         friend: Int = 0, calendar: Calendar = Calendar(identifier: .gregorian)) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = books.filter { book in
            guard friend == 0 || book.people.contains(friend) else { return false }
            if let month, !calendar.isDate(book.calendarDate(in: calendar), equalTo: month, toGranularity: .month) { return false }
            return text.isEmpty || book.title.localizedCaseInsensitiveContains(text)
                || book.scenes.values.contains { scene in
                    scene.title.localizedCaseInsensitiveContains(text)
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
    var libraryCover: String? {
        (photos.first { $0.isPick } ?? photos.first)?.source
    }
}
