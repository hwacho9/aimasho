import Foundation

/// Represent a camera's local calendar day as midnight UTC, independent of travel
/// and daylight saving. The original fields remain wall-clock minutes and hours.
enum DiaryTimeline {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static func day(of date: Date, in zone: TimeZone = .current) -> Date {
        var local = utc
        local.timeZone = zone
        let stamp = local.dateComponents([.year, .month, .day], from: date)
        return utc.date(from: stamp) ?? utc.startOfDay(for: date)
    }

    static func day(year: Int, month: Int, day: Int) -> Date? {
        let parts = DateComponents(year: year, month: month, day: day)
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              parts.isValidDate(in: utc) else { return nil }
        return utc.date(from: parts)
    }

    static func adding(days: Int, to day: Date) -> Date {
        utc.date(byAdding: .day, value: days, to: day) ?? day
    }

    static func days(from start: Date, to end: Date) -> Int {
        utc.dateComponents([.day], from: utc.startOfDay(for: start), to: utc.startOfDay(for: end)).day ?? 0
    }

    static func isValid(dayOffset: Int?) -> Bool {
        (-3_652_058...3_652_058).contains(dayOffset ?? 0)
    }

    // Existing hour keys 0...23 belong to the diary's start date. Floor division
    // keeps 23:59 on the previous day in slot -1, not on the start date.
    static func hour(dayOffset: Int?, minute: Int) -> Int {
        (dayOffset ?? 0) * 24 + minute / 60
    }

    static func clockHour(_ hour: Int) -> Int { (hour % 24 + 24) % 24 }

    static func dayOffset(for hour: Int) -> Int {
        hour / 24 - (hour % 24 < 0 ? 1 : 0)
    }
}

/// Only the place name selected by the author belongs to the diary.
enum DiaryPlace {
    static let limit = 80

    static func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func isValid(_ value: String?) -> Bool {
        guard let name = normalized(value) else { return true }
        return name.count <= limit && name.utf8.count <= 512 && name.rangeOfCharacter(from: .newlines) == nil
    }
}

struct DiaryPhoto: Identifiable, Equatable, Codable {
    var id = UUID()
    let source: String
    var minute: Int
    let person: Int
    var isPick = false
    var place: String?
    var dayOffset: Int?

    var hourKey: Int { DiaryTimeline.hour(dayOffset: dayOffset, minute: minute) }
    var timelineMinute: Int { (dayOffset ?? 0) * 1440 + minute }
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

    // A photo deletion may remove the last sheet. Keep its notes on the last visible page.
    fileprivate func visiblePage(lastPage: Int) -> Int {
        min(lastPage, max(0, page ?? 0))
    }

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
                    ["電車", "クリームソーダ", "貝殻", "太陽", "さくらんぼ", "ハート", "花", "カメラ"][i],
                    ["Train", "Cream soda", "Seashell", "Sun", "Cherries", "Heart", "Flower", "Camera"][i])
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
    var photoOrder: [UUID]?
    // Sheets are numbered independently within each hour, starting at zero.
    var pagePlaces: [Int: String]?

    var isEmpty: Bool {
        notes.isEmpty && stickers.isEmpty && title.isEmpty && photoOrder == nil && pagePlaces?.isEmpty != false
    }

    mutating func prunePhotoOrder(to valid: Set<UUID>) {
        guard let photoOrder else { return }
        let kept = photoOrder.filter(valid.contains)
        self.photoOrder = kept.count > 1 ? kept : nil
    }
}

/// A confirmation describes the hour as it appeared when the user chose to delete.
/// A sync can change page boundaries or the content of a note while the alert is open.
struct DiaryPageRemoval: Equatable {
    let bookID: UUID
    let hour: Int
    let page: Int
    fileprivate let userID: String?
    fileprivate let hourPhotos: [DiaryPhoto]
    fileprivate let scene: DiaryScene
    fileprivate let lastPage: Int

    fileprivate var photos: ArraySlice<DiaryPhoto> {
        hourPhotos.dropFirst(page * DiaryBook.photosPerPage).prefix(DiaryBook.photosPerPage)
    }

    var photoCount: Int { photos.count }
    var noteCount: Int { scene.notes.filter { $0.visiblePage(lastPage: lastPage) == page }.count }
    var clearsScene: Bool { lastPage == 0 }
    var hasPlace: Bool { scene.pagePlaces?[page] != nil }
}

struct DiaryBook: Equatable, Identifiable, Codable {
    var id = UUID()
    var title: String
    var japanese: String?
    var date: Date
    var people: [Int]
    var place: String?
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

    var startDay: Date {
        DiaryTimeline.day(of: date, in: dayZone.flatMap(TimeZone.init(identifier:)) ?? .current)
    }

    func day(for hour: Int) -> Date {
        DiaryTimeline.adding(days: DiaryTimeline.dayOffset(for: hour), to: startDay)
    }

    var hasOtherDays: Bool { hours.contains { !(0..<24).contains($0) } }

    var hours: [Int] {
        let written = scenes.compactMap { key, scene in scene.isEmpty ? nil : key }
        let all = Set(photos.map(\.hourKey) + written)
        return all.isEmpty ? [startMinute / 60] : all.sorted()
    }

    func scene(at hour: Int) -> DiaryScene { scenes[hour] ?? DiaryScene() }
    func pictures(at hour: Int) -> [DiaryPhoto] { photos.filter { $0.hourKey == hour } }

    // Keep the timeline chronological. A manually arranged hour shows new photos
    // after the arranged slots, even if the camera timestamp is earlier.
    private func arrangedPictures(at hour: Int) -> [DiaryPhoto] {
        let pictures = pictures(at: hour)
        guard let order = scenes[hour]?.photoOrder else { return pictures }
        var remaining = Dictionary(pictures.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let placed = order.compactMap { remaining.removeValue(forKey: $0) }
        return placed + pictures.filter { remaining[$0.id] != nil }
    }

    @discardableResult
    mutating func swapPhotos(_ first: UUID, _ second: UUID, at hour: Int, page: Int) -> Bool {
        guard first != second else { return false }
        var order = arrangedPictures(at: hour).map(\.id)
        guard let a = order.firstIndex(of: first), let b = order.firstIndex(of: second),
              a / Self.photosPerPage == page, b / Self.photosPerPage == page else { return false }
        order.swapAt(a, b)
        edit(hour) { $0.photoOrder = order }
        return true
    }

    private mutating func pruneLayout(at hour: Int) {
        guard let scene = scenes[hour], scene.photoOrder != nil || scene.pagePlaces != nil else { return }
        let valid = Set(pictures(at: hour).map(\.id))
        let count = Self.pageCount(photoCount: valid.count)
        edit(hour) {
            $0.prunePhotoOrder(to: valid)
            $0.pagePlaces = $0.pagePlaces?.filter { (0..<count).contains($0.key) }
        }
    }

    mutating func add(_ batch: [DiaryPhoto]) {
        var existing = Set(photos.map(\.id))
        for photo in batch where people.contains(photo.person) && (0..<1440).contains(photo.minute) {
            guard DiaryTimeline.isValid(dayOffset: photo.dayOffset),
                  sharing == nil || photo.person == 0, existing.insert(photo.id).inserted else { continue }
            photos.append(photo)
        }
        photos.sort { $0.timelineMinute < $1.timelineMinute }
    }

    mutating func pick(_ id: UUID) {
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return }
        photos[i].isPick.toggle()
    }

    mutating func retime(_ id: UUID, minute: Int, dayOffset: Int? = nil) {
        guard (0..<1440).contains(minute), DiaryTimeline.isValid(dayOffset: dayOffset),
              let i = photos.firstIndex(where: { $0.id == id }) else { return }
        guard canEditPhoto(photos[i]) else { return }
        let previousHour = photos[i].hourKey
        photos[i].minute = minute
        if let dayOffset { photos[i].dayOffset = dayOffset == 0 ? nil : dayOffset }
        let nextHour = photos[i].hourKey
        photos.sort { $0.timelineMinute < $1.timelineMinute }
        if previousHour != nextHour { pruneLayout(at: previousHour) }
    }

    static let photosPerPage = 4

    func pageCount(at hour: Int) -> Int {
        Self.pageCount(photoCount: pictures(at: hour).count)
    }

    private static func pageCount(photoCount count: Int) -> Int {
        return max(1, (count + Self.photosPerPage - 1) / Self.photosPerPage)
    }

    func pagePhotos(at hour: Int, page: Int) -> [DiaryPhoto] {
        guard (0..<pageCount(at: hour)).contains(page) else { return [] }
        return Array(arrangedPictures(at: hour).dropFirst(page * Self.photosPerPage).prefix(Self.photosPerPage))
    }

    func pageNotes(at hour: Int, page: Int) -> [DiaryNote] {
        let lastPage = pageCount(at: hour) - 1
        return scene(at: hour).notes.filter { $0.visiblePage(lastPage: lastPage) == page }
    }

    func pagePlace(at hour: Int, page: Int) -> String? {
        DiaryPlace.normalized(scenes[hour]?.pagePlaces?[page])
    }

    @discardableResult
    mutating func setPagePlace(_ value: String?, at hour: Int, page: Int) -> Bool {
        guard hours.contains(hour), (0..<pageCount(at: hour)).contains(page),
              DiaryPlace.isValid(value) else { return false }
        edit(hour) { scene in
            var places = scene.pagePlaces ?? [:]
            places[page] = DiaryPlace.normalized(value)
            scene.pagePlaces = places
        }
        return true
    }

    func canEditPhoto(_ photo: DiaryPhoto) -> Bool {
        sharing == nil || photo.person == 0
    }

    @discardableResult
    mutating func setPhotoPlace(_ value: String?, for id: UUID) -> Bool {
        guard DiaryPlace.isValid(value), let index = photos.firstIndex(where: { $0.id == id }),
              canEditPhoto(photos[index]) else { return false }
        photos[index].place = DiaryPlace.normalized(value)
        return true
    }

    func pageRemoval(at hour: Int, page: Int) -> DiaryPageRemoval? {
        let photos = arrangedPictures(at: hour)
        let scene = scene(at: hour)
        let lastPage = Self.pageCount(photoCount: photos.count) - 1
        guard (0...lastPage).contains(page),
              !photos.isEmpty || !scene.isEmpty else { return nil }
        let target = DiaryPageRemoval(bookID: id, hour: hour, page: page, userID: sharing?.userID,
                                      hourPhotos: photos, scene: scene, lastPage: lastPage)
        if sharing != nil {
            // Moving a later note to the preceding sheet also requires its author's permission.
            guard target.photos.allSatisfy({ $0.person == 0 }),
                  scene.notes.allSatisfy({ $0.person == 0 || $0.visiblePage(lastPage: lastPage) < page })
            else { return nil }
        }
        return target
    }

    @discardableResult mutating func removePage(_ target: DiaryPageRemoval) -> Bool {
        guard pageRemoval(at: target.hour, page: target.page) == target else { return false }
        var updated = self
        for photo in target.photos {
            guard updated.remove(photo.id) == photo else { return false }
        }
        if target.clearsScene {
            updated.scenes[target.hour] = nil
        } else {
            // Reindex from the original sheet map, before removing photos pruned the last sheet.
            updated.edit(target.hour) { scene in
                var places: [Int: String] = [:]
                for (page, name) in target.scene.pagePlaces ?? [:] where page != target.page {
                    places[page > target.page ? page - 1 : page] = name
                }
                scene.pagePlaces = places
                scene.notes = scene.notes.compactMap { note in
                    let page = note.visiblePage(lastPage: target.lastPage)
                    if page == target.page { return nil }
                    var kept = note
                    if page > target.page { kept.page = page - 1 }
                    return kept
                }
            }
        }
        self = updated
        return true
    }

    func spread(for id: UUID) -> (hour: Int, pair: Int)? {
        guard let photo = photos.first(where: { $0.id == id }) else { return nil }
        let hour = photo.hourKey
        guard let index = arrangedPictures(at: hour).firstIndex(where: { $0.id == id }) else { return nil }
        return (hour, index / Self.photosPerPage)
    }

    @discardableResult mutating func remove(_ id: UUID) -> DiaryPhoto? {
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return nil }
        if sharing != nil {
            guard photos[i].person == 0 else { return nil }
            // A timed-out upload may already be on the server. Keep the deletion until acknowledged.
            pendingPhotoRemovals = (pendingPhotoRemovals ?? []).union([id])
        }
        let removed = photos.remove(at: i)
        pruneLayout(at: removed.hourKey)
        return removed
    }

    mutating func edit(_ hour: Int, restoring: Bool = false, _ change: (inout DiaryScene) -> Void) {
        // Imported photos establish extra days. A restored scene can be the
        // last thing left on a day after its author removed the final photo.
        guard DiaryTimeline.isValid(dayOffset: DiaryTimeline.dayOffset(for: hour)),
              restoring || (0..<24).contains(hour) || scenes[hour] != nil || photos.contains(where: { $0.hourKey == hour })
        else { return }
        var updated = scene(at: hour)
        change(&updated)
        if updated.pagePlaces?.isEmpty == true { updated.pagePlaces = nil }
        scenes[hour] = updated.isEmpty ? nil : updated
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
        if lang == .en { style = .dateTime.month(.abbreviated).day().locale(lang.locale) }
        style.timeZone = calendar.timeZone
        let stamp = time.formatted(style)
        insert(DiaryBook(title: lang("\(stamp)의 기록", "\(stamp)の記録", "\(stamp) diary"),
                         date: time, people: [0], dayZone: calendar.timeZone.identifier))
    }
}
