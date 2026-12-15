import XCTest
@testable import Aimasho

final class PlanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_786_996_800)

    private func example(people: [Int] = [0, 1, 2]) -> MeetupPlan {
        var plan = MeetupPlan(title: "  작은 여행 ", people: people, tasks: ["集合"], now: now)
        plan.startVoting()
        return plan
    }

    func testProposalRequiresATitleAndOneToTwelveDistinctDays() throws {
        var plan = MeetupPlan(title: " ", people: [0, 3], now: now)
        plan.startVoting()
        XCTAssertEqual(plan.step, .create)
        plan.title = "日帰り"
        for option in plan.options { plan.toggleDay(option.day, now: now) }
        XCTAssertFalse(plan.ready)
        plan.toggleDay(now.addingTimeInterval(-86_400), now: now)
        XCTAssertTrue(plan.options.isEmpty)
        for index in 0..<13 {
            let day = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: index, to: now))
            plan.toggleDay(day, now: now)
        }
        XCTAssertTrue(plan.ready)
        XCTAssertEqual(plan.options.count, MeetupPlan.limit)
        plan.toggleDay(now, now: now)
        XCTAssertEqual(plan.options.count, MeetupPlan.limit - 1)
        plan.togglePerson(3)
        XCTAssertEqual(plan.people, [0, 3])
    }

    func testRecommendedDayPrioritisesEligibleGroupThenMostYesThenEarliest() {
        var plan = example()
        let days = plan.options.map(\.day)
        XCTAssertEqual(plan.title, "작은 여행")
        XCTAssertEqual(plan.choice?.day, days[1])
        plan.cycleVote(day: days[1], person: 0)
        XCTAssertEqual(plan.choice?.day, days[0])
        plan.cycleVote(day: days[0], person: 0)
        plan.cycleVote(day: days[0], person: 0)
        XCTAssertEqual(plan.choice?.day, days[1])
        plan.pickedDay = days[0]
        XCTAssertNil(plan.meeting)
        plan.step = .create
        plan.startVoting()
        XCTAssertEqual(plan.options[0].answers[0], .no)
    }

    func testGuestCanDeclineAllDaysAndReviseWithoutSubmittingPartialAnswers() {
        var plan = example(people: [0, 3])
        let declined = Dictionary(uniqueKeysWithValues: plan.options.map { ($0.day, MeetupPlan.Answer.no) })
        XCTAssertFalse(plan.submitGuest(name: "   ", answers: declined))
        XCTAssertFalse(plan.submitGuest(name: "Sora", answers: [plan.options[0].day: .yes]))
        XCTAssertTrue(plan.submitGuest(name: " Sora  ", answers: declined))
        XCTAssertNil(plan.sharedWithGuest)
        XCTAssertNil(plan.meeting)
        var revised = declined
        revised[plan.options[1].day] = .maybe
        XCTAssertTrue(plan.submitGuest(name: "Sora", answers: revised))
        XCTAssertEqual(plan.guestName, "Sora")
        XCTAssertEqual(plan.sharedWithGuest?.day, plan.options[1].day)
        XCTAssertEqual(plan.attendees, [0, 3])
        plan.togglePerson(1)
        XCTAssertTrue(plan.guestName.isEmpty)
    }

    func testExcludedFriendGetsNoShareAndRemainderIsNotLost() {
        var plan = example(people: [0, 1, 2, 3])
        plan.pickedDay = plan.options[2].day
        plan.yen = 3_001
        XCTAssertEqual(plan.attendees, [0, 1, 3])
        XCTAssertEqual(plan.people.map { plan.share(for: $0) }, [1_001, 1_000, 0, 1_000])
        XCTAssertEqual(plan.recommendedStation, .sannomiya)
    }

    func testTravelTimeUsesProfileIDAndCanCrossMidnight() throws {
        var plan = example(people: [0, 3])
        let calendar = Calendar.current
        plan.time = try XCTUnwrap(calendar.date(bySettingHour: 0, minute: 10, second: 0, of: now))
        plan.station = .motomachi
        plan.early = 5
        let meeting = try XCTUnwrap(plan.meeting)
        let departure = plan.departure(for: 3, meeting: meeting)
        XCTAssertFalse(calendar.isDate(departure, inSameDayAs: meeting))
        XCTAssertEqual(meeting.timeIntervalSince(departure), 28 * 60)
    }

    func testSavingDismissingAndFinishingDoNotOverwriteAnotherPlan() throws {
        let suite = "PlanTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var plans = PendingPlans(defaults: defaults)
        let other = example(people: [0, 2])
        var plan = example()
        plans.save(plan)
        plans.save(other)
        plan.step = .outing
        plan.tasks[0].done = true
        plans.save(plan)
        var reopened = PendingPlans(defaults: defaults)
        XCTAssertEqual(reopened.items, [plan, other])
        reopened.remove(plan.id)
        XCTAssertEqual(PendingPlans(defaults: defaults).items, [other])
    }

    func testMalformedDraftsAreBackedUpOnceBeforeSavingNewPlans() throws {
        let suite = "PlanTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let damaged = Data([0xff, 0x00, 0x12])
        defaults.set(damaged, forKey: PendingPlans.key)
        var drafts = PendingPlans(defaults: defaults)
        XCTAssertTrue(drafts.items.isEmpty)
        XCTAssertEqual(defaults.data(forKey: PendingPlans.key), damaged)
        let newPlan = example()
        drafts.save(newPlan)
        drafts.save(newPlan)
        let backups = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix(PendingPlans.key + ".backup.") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(backups.first?.value as? Data, damaged)
        XCTAssertEqual(PendingPlans(defaults: defaults).items, [newPlan])
    }
}
