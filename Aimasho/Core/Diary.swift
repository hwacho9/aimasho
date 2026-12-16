import Foundation

struct DiaryPhoto: Identifiable, Equatable, Codable {
    var id = UUID()
    let source: String
    var minute: Int
    let person: Int
    var isPick = false

    var time: String { String(format: "%02d:%02d", minute / 60, minute % 60) }
}

struct DiaryNote: Identifiable, Equatable, Codable {
    var id = UUID()
    var person: Int
    var body: String
    var japanese: String?
    var x: Double?
    var y: Double?
    var page: Int?

    mutating func move(x: Double, y: Double, page: Int) {
        guard x.isFinite, y.isFinite else { return }
        self.x = min(1, max(0, x))
        self.y = min(1, max(0, y))
        self.page = max(0, page)
    }
}

struct DiarySticker: Identifiable, Equatable, Codable {
    var id = UUID()
    let kind: String
    var x: Double
    var y: Double

    static let kinds = ["train", "soda", "shell", "sun", "cherry", "heart", "flower", "camera"]
    static func label(for kind: String, lang: Language) -> String {
        guard let i = kinds.firstIndex(of: kind) else { return kind }
        return lang(["전차", "크림소다", "조개", "해님", "체리", "하트", "꽃", "카메라"][i],
                    ["電車", "クリームソーダ", "貝殻", "太陽", "さくらんぼ", "ハート", "花", "カメラ"][i])
    }

    mutating func move(x: Double, y: Double) {
        self.x = min(0.91, max(0.09, x))
        self.y = min(0.86, max(0.14, y))
    }
}

struct DiaryScene: Equatable, Codable {
    var title = ""
    var japanese: String?
    var notes: [DiaryNote] = []
    var stickers: [DiarySticker] = []

    var isEmpty: Bool { notes.isEmpty && stickers.isEmpty && title.isEmpty }
}

struct DiaryBook: Equatable, Identifiable, Codable {
    var id = UUID()
    var title: String
    var japanese: String?
    var date: Date
    var people: [Int]
    var photos: [DiaryPhoto] = []
    var scenes: [Int: DiaryScene] = [:]
    var isSample = false
    var plan: ArchivedPlan?
    var paperID: String?
    var dayZone: String?
    var sharing: SharedBinding?
    var pendingPhotoRemovals: Set<UUID>?

    // An outing keeps its local calendar day even after the device changes time zone.
    func calendarDate(in calendar: Calendar = .current) -> Date {
        guard let dayZone, let origin = TimeZone(identifier: dayZone),
              origin != calendar.timeZone else { return date }
        var source = calendar
        source.timeZone = origin
        let stamp = source.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return calendar.date(from: stamp) ?? date
    }

    var picks: [DiaryPhoto] {
        photos.filter(\.isPick)
    }

    var startMinute: Int {
        var calendar = Calendar.current
        if let dayZone, let zone = TimeZone(identifier: dayZone) { calendar.timeZone = zone }
        return calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    var hours: [Int] {
        let written = scenes.compactMap { key, scene in scene.isEmpty ? nil : key }
        let all = Set(photos.map { $0.minute / 60 } + written)
        return all.isEmpty ? [startMinute / 60] : all.sorted()
    }

    func scene(at hour: Int) -> DiaryScene { scenes[hour] ?? DiaryScene() }
    func pictures(at hour: Int) -> [DiaryPhoto] { photos.filter { $0.minute / 60 == hour } }

    mutating func add(_ batch: [DiaryPhoto]) {
        var existing = Set(photos.map(\.id))
        for photo in batch where people.contains(photo.person) && (0..<1440).contains(photo.minute) {
            guard sharing == nil || photo.person == 0, existing.insert(photo.id).inserted else { continue }
            photos.append(photo)
        }
        photos.sort { $0.minute < $1.minute }
    }

    mutating func pick(_ id: UUID) {
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return }
        photos[i].isPick.toggle()
    }

    mutating func retime(_ id: UUID, minute: Int) {
        guard (0..<1440).contains(minute), let i = photos.firstIndex(where: { $0.id == id }) else { return }
        guard sharing == nil || photos[i].person == 0 else { return }
        photos[i].minute = minute
        photos.sort { $0.minute < $1.minute }
    }

    static let photosPerPage = 4

    func pageCount(at hour: Int) -> Int {
        let count = pictures(at: hour).count
        return max(1, (count + Self.photosPerPage - 1) / Self.photosPerPage)
    }

    func pagePhotos(at hour: Int, page: Int) -> [DiaryPhoto] {
        guard (0..<pageCount(at: hour)).contains(page) else { return [] }
        return Array(pictures(at: hour).dropFirst(page * Self.photosPerPage).prefix(Self.photosPerPage))
    }

    func pageNotes(at hour: Int, page: Int) -> [DiaryNote] {
        // A photo deletion may remove the last sheet. Keep its notes accessible.
        let lastPage = pageCount(at: hour) - 1
        return scene(at: hour).notes.filter { min(lastPage, max(0, $0.page ?? 0)) == page }
    }

    func spread(for id: UUID) -> (hour: Int, pair: Int)? {
        guard let photo = photos.first(where: { $0.id == id }) else { return nil }
        let hour = photo.minute / 60
        guard let index = pictures(at: hour).firstIndex(where: { $0.id == id }) else { return nil }
        return (hour, index / Self.photosPerPage)
    }

    @discardableResult mutating func remove(_ id: UUID) -> DiaryPhoto? {
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return nil }
        if sharing != nil {
            guard photos[i].person == 0 else { return nil }
            // A timed-out upload may already be on the server. Keep the deletion until acknowledged.
            pendingPhotoRemovals = (pendingPhotoRemovals ?? []).union([id])
        }
        return photos.remove(at: i)
    }

    mutating func edit(_ hour: Int, _ change: (inout DiaryScene) -> Void) {
        guard (0..<24).contains(hour) else { return }
        var updated = scene(at: hour)
        change(&updated)
        scenes[hour] = updated.isEmpty ? nil : updated
    }

    func localized(_ lang: Language) -> DiaryBook {
        guard lang == .ja, isSample else { return self }
        var copy = self
        copy.title = japanese ?? title
        copy.scenes = scenes.mapValues { scene in
            var scene = scene
            scene.title = scene.japanese ?? scene.title
            scene.notes = scene.notes.map { note in
                var note = note
                note.body = note.japanese ?? note.body
                return note
            }
            return scene
        }
        return copy
    }
}

struct DiaryArchive: Codable, Equatable {
    var books: [DiaryBook]
    var activeID: UUID?
    var current: DiaryBook? { books.first { $0.id == activeID } ?? books.first }

    init(books: [DiaryBook]) {
        self.books = books
        activeID = books.first?.id
    }

    mutating func update(_ change: (inout DiaryBook) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == activeID }) ?? books.indices.first else { return }
        change(&books[i])
    }

    mutating func insert(_ book: DiaryBook) {
        books.insert(book, at: 0)
        activeID = book.id
    }

    mutating func remove(_ id: UUID) {
        books.removeAll { $0.id == id }
        if activeID == id { activeID = books.first?.id }
    }
}

struct DiaryDisk {
    let url: URL
    func load() throws -> DiaryArchive? {
        do {
            return try JSONDecoder().decode(DiaryArchive.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func save(_ archive: DiaryArchive) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(archive).write(to: url, options: .atomic)
    }
}

extension DiaryArchive {
    /// Quick capture never opts the user into sharing, even if a shared book was last open.
    func bookForCapture(at time: Date, calendar: Calendar = .current) -> DiaryBook? {
        func matches(_ book: DiaryBook) -> Bool {
            !book.isSample && book.sharing == nil && calendar.isDate(book.calendarDate(in: calendar), inSameDayAs: time)
        }
        if let current, matches(current) { return current }
        return books.first(where: matches)
    }

    mutating func ensureDay(at time: Date, lang: Language, calendar: Calendar = .current) {
        if let target = bookForCapture(at: time, calendar: calendar) {
            activeID = target.id
            return
        }
        var style = Date.FormatStyle.dateTime.month(.defaultDigits).day().locale(lang.locale)
        style.timeZone = calendar.timeZone
        let stamp = time.formatted(style)
        insert(DiaryBook(title: lang("\(stamp)의 기록", "\(stamp)の記録"), date: time, people: [0], dayZone: calendar.timeZone.identifier))
    }
}
