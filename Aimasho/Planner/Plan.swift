import Foundation

/// The on-device plan is independent of the journal until the outing ends.
struct MeetupPlan: Identifiable, Equatable, Codable {
    enum Step: Int, Codable, CaseIterable {
        case create, vote, place, outing
    }

    enum Answer: Int, Codable, CaseIterable {
        case yes, maybe, no
        var next: Self {
            switch self {
            case .yes: .maybe
            case .maybe: .no
            case .no: .yes
            }
        }
    }

    struct Option: Identifiable, Equatable, Codable {
        var id: Date { day }
        var day: Date
        var answers: [Int: Answer] = [:]

        func attendees(_ people: [Int]) -> [Int] {
            people.filter { answers[$0] == .yes || answers[$0] == .maybe }
        }

        func isPossible(_ people: [Int]) -> Bool {
            let available = attendees(people)
            return available.contains(0) && available.count >= 2
        }
    }

    enum Station: Int, Codable, CaseIterable {
        case sannomiya, motomachi, kobe

        // Prototype travel times, indexed by profile rather than by ballot column.
        func minutes(for person: Int) -> Int {
            let values = [[23, 21, 25, 18], [16, 27, 33, 23], [10, 35, 39, 29]][rawValue]
            return values.indices.contains(person) ? values[person] : 0
        }

        func spread(for people: [Int]) -> Int {
            let times = people.map { minutes(for: $0) }
            return (times.max() ?? 0) - (times.min() ?? 0)
        }
    }

    struct TaskItem: Identifiable, Codable, Equatable {
        var id = UUID()
        var title: String
        var done = false
    }

    static let limit = 12
    var id = UUID()
    var step: Step = .create
    var title: String
    var people: [Int]
    var options: [Option]
    var time: Date
    var pickedDay: Date?
    var guestName = ""
    var station: Station = .sannomiya
    var early = 5
    var tasks: [TaskItem]
    var yen = 0

    init(title: String, people: [Int], tasks: [String] = [], now: Date = .now) {
        self.title = title
        let friends = (1...3).filter { people.contains($0) }
        self.people = [0] + (friends.isEmpty ? [1] : friends)
        self.tasks = tasks.map { TaskItem(title: $0) }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        time = calendar.date(bySettingHour: 13, minute: 0, second: 0, of: now) ?? now
        options = [3, 4, 6].compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { Option(day: $0) }
        }
    }

    var ready: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !options.isEmpty && people.count >= 2
    }

    mutating func togglePerson(_ person: Int) {
        guard (1...3).contains(person) else { return }
        let previousGuest = people.dropFirst().first
        if people.contains(person) {
            guard people.count > 2 else { return }
            people.removeAll { $0 == person }
            for i in options.indices { options[i].answers[person] = nil }
        } else {
            people.append(person)
            people.sort()
        }
        if previousGuest != people.dropFirst().first { guestName = "" }
        pickedDay = nil
    }

    mutating func toggleDay(_ day: Date, now: Date = .now) {
        let calendar = Calendar.current
        let date = calendar.startOfDay(for: day)
        if let index = options.firstIndex(where: { calendar.isDate($0.day, inSameDayAs: date) }) {
            options.remove(at: index)
        } else {
            guard date >= calendar.startOfDay(for: now), options.count < Self.limit else { return }
            options.append(Option(day: date))
            options.sort { $0.day < $1.day }
        }
        pickedDay = nil
    }

    /// Only fill missing cells. Revisiting the calendar must preserve edited votes.
    mutating func startVoting() {
        guard ready else { return }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let samples: [[Answer]] = [[.yes, .maybe, .yes, .yes], [.yes, .yes, .yes, .yes], [.yes, .yes, .no, .maybe]]
        for row in options.indices {
            let example = samples[options.count == 1 ? 1 : row % samples.count]
            for (column, person) in people.enumerated() where options[row].answers[person] == nil {
                options[row].answers[person] = example[column]
            }
        }
        step = .vote
    }

    private func outranks(_ a: Option, _ b: Option) -> Bool {
        let aYes = people.filter { a.answers[$0] == .yes }.count
        let bYes = people.filter { b.answers[$0] == .yes }.count
        return (-a.attendees(people).count, -aYes, a.day) < (-b.attendees(people).count, -bYes, b.day)
    }

    var best: Option? {
        options.filter { $0.isPossible(people) }.min(by: outranks)
    }

    var choice: Option? { options.first { $0.day == pickedDay } ?? best ?? options.first }
    var attendees: [Int] { choice?.attendees(people) ?? [] }
    var recommendedStation: Station {
        Station.allCases.min { $0.spread(for: attendees) < $1.spread(for: attendees) } ?? .sannomiya
    }

    mutating func cycleVote(day: Date, person: Int) {
        guard let i = options.firstIndex(where: { $0.day == day }),
              let choice = options[i].answers[person] else { return }
        options[i].answers[person] = choice.next
    }

    @discardableResult
    mutating func submitGuest(name: String, answers: [Date: Answer]) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let person = people.dropFirst().first, !options.isEmpty,
              options.allSatisfy({ answers[$0.day] != nil }) else { return false }
        guestName = String(name.prefix(16))
        for i in options.indices { options[i].answers[person] = answers[options[i].day] }
        pickedDay = nil
        return true
    }

    var sharedWithGuest: Option? {
        guard let guest = people.dropFirst().first else { return nil }
        return options.filter {
            $0.isPossible(people) && $0.attendees(people).contains(guest)
        }.min(by: outranks)
    }

    func date(on day: Date) -> Date {
        let calendar = Calendar.current
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: clock.hour ?? 13, minute: clock.minute ?? 0, second: 0, of: day) ?? day
    }

    var meeting: Date? {
        guard let option = choice, option.isPossible(people) else { return nil }
        return date(on: option.day)
    }

    func departure(for person: Int, meeting: Date) -> Date {
        meeting.addingTimeInterval(-60 * Double(station.minutes(for: person) + early))
    }

    func share(for person: Int) -> Int {
        let group = attendees
        guard let index = group.firstIndex(of: person) else { return 0 }
        return yen / group.count + (index < yen % group.count ? 1 : 0)
    }
}

struct PendingPlans {
    private let defaults: UserDefaults
    static let key = "aimasho.planner.drafts.v1"
    private var unreadable: Data?
    private(set) var items: [MeetupPlan]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key) {
            do {
                items = try JSONDecoder().decode([MeetupPlan].self, from: data)
            } catch {
                unreadable = data
                items = []
            }
        } else {
            items = []
        }
    }

    mutating func save(_ plan: MeetupPlan) {
        items.removeAll { $0.id == plan.id }
        items.insert(plan, at: 0)
        persist()
    }

    mutating func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    private mutating func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        if let unreadable {
            defaults.set(unreadable, forKey: Self.key + ".backup." + UUID().uuidString)
            self.unreadable = nil
        }
        defaults.set(data, forKey: Self.key)
    }
}
