import XCTest
import LiftSync
@testable import LiftFace

final class FaceTimelineTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    private let locale = Locale(identifier: "en_US")
    private let goals = DayGoals(calories: 2300, protein: 160, carbs: 167, fat: 49, steps: 10_000)

    private func date(_ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))!
    }

    func testRestEndAndStaleEntriesAreInOrder() {
        let now = date(12, 29, 16)
        let phone = DayTotals(calories: 500, protein: 0, carbs: 0, fat: 0, dayKey: "2026-12-29",
                              generatedAt: now.addingTimeInterval(-3600))
        let workout = WorkoutFaceSnapshot(title: "Bench · set 1 of 3", prescription: "185 x 8",
                                          restEndsAt: now.addingTimeInterval(60), updatedAt: now)
        let inputs = FaceInputs(ledger: [], phone: phone, goals: goals, steps: .count(10), stepsEverRead: true,
                                workout: workout)
        let entries = FaceTimeline.entries(now: now, calendar: calendar, locale: locale, inputs: inputs)

        XCTAssertEqual(entries.map(\.date), entries.map(\.date).sorted())
        XCTAssertEqual(Set(entries.map(\.date)).count, entries.count, "de-duplicated")
        XCTAssertEqual(entries.first?.date, now)
        XCTAssertTrue(entries.first?.state.workout?.resting(at: now) ?? false)
        // When the rest ends the state has no countdown.
        let afterRest = entries.first { $0.date == now.addingTimeInterval(60) }
        XCTAssertNotNil(afterRest)
        XCTAssertNil(afterRest?.state.workout?.restEndsAt)
        // When the totals pass two hours old the stale label appears: 3600 + 7201 s after generation... i.e. 7201 s after it.
        let staleAt = phone.generatedAt.addingTimeInterval(7_201)
        let stale = entries.first { $0.date == staleAt }
        XCTAssertNotNil(stale)
        XCTAssertNotNil(stale?.state.day.staleLabel)
        XCTAssertNil(entries.first?.state.day.staleLabel)
    }

    func testARestThatCrossesMidnightStillGetsItsEndEntry() {
        let now = date(12, 29, 23, 58)
        let end = date(12, 30, 0, 3)
        let workout = WorkoutFaceSnapshot(title: "Squat · set 2 of 5", prescription: "225 x 5",
                                          restEndsAt: end, updatedAt: now)
        let inputs = FaceInputs(ledger: [], phone: nil, goals: goals, steps: .count(10), stepsEverRead: true,
                                workout: workout)
        let entries = FaceTimeline.entries(now: now, calendar: calendar, locale: locale, inputs: inputs)
        let atEnd = entries.first { $0.date == end }
        XCTAssertNotNil(atEnd, "without it the countdown counts up on the complication after midnight")
        XCTAssertNil(atEnd?.state.workout?.restEndsAt)
    }

    func testTheMidnightEntryIsTheNewDay() {
        let now = date(12, 29, 22)
        let today = DayLedger.Entry(food: WatchFood(name: "F", kcal: 900, protein: 0, fat: 0, carbs: 0, fibre: 0),
                                    grams: 100, loggedAt: now, syncID: nil, calendar: calendar)
        let phone = DayTotals(calories: 1500, protein: 0, carbs: 0, fat: 0, dayKey: "2026-12-29", generatedAt: now)
        let inputs = FaceInputs(ledger: [today], phone: phone, goals: goals, steps: .count(8000),
                                stepsEverRead: true, workout: nil)
        let entries = FaceTimeline.entries(now: now, calendar: calendar, locale: locale, inputs: inputs)
        let midnight = date(12, 30, 0)
        let last = entries.last
        XCTAssertEqual(last?.date, midnight)
        XCTAssertEqual(last?.state.day.kcal.text, "0 of 2,300 kcal", "yesterday is not counted")
        XCTAssertEqual(last?.state.day.steps, "0 steps", "steps roll over to the new day's count")
        XCTAssertEqual(entries.first?.state.day.kcal.text, "2,400 / 2,300 kcal")
    }

    func testTheMidnightEntryOnTheTwentyFiveHourDayIsExactlyStartOfDay() {
        // DST ends 2026-11-01 in New York: the 1st has 25 hours.
        let now = date(11, 1, 12)
        let inputs = FaceInputs(ledger: [], phone: nil, goals: goals, steps: .count(0), stepsEverRead: true, workout: nil)
        let entries = FaceTimeline.entries(now: now, calendar: calendar, locale: locale, inputs: inputs)
        let expected = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now)!)
        XCTAssertEqual(entries.last?.date, expected)
        XCTAssertNotEqual(entries.last?.date, calendar.startOfDay(for: now).addingTimeInterval(86_400),
                          "stepping a day in seconds lands an hour off")
    }

    func testStepsRollOverWithoutBecomingAConfidentZeroUnlessAlreadyAllowed() {
        let now = date(12, 29, 22)
        let denied = FaceInputs(ledger: [], phone: nil, goals: goals, steps: .needsPermission,
                                stepsEverRead: false, workout: nil)
        let entries = FaceTimeline.entries(now: now, calendar: calendar, locale: locale, inputs: denied)
        XCTAssertEqual(entries.last?.state.day.steps, "Steps: allow in LIFT")
        XCTAssertFalse(entries.map { $0.state.day.steps }.contains("0 steps"))
    }

    func testAKilledWorkoutExpiresOnTheTimelineEvenAfterMidnight() {
        // Killed at 6 pm: the snapshot is only 6 hours old at midnight, so the
        // midnight entry still shows it. The entry that clears it has to exist.
        let now = date(12, 29, 18)
        let workout = WorkoutFaceSnapshot(title: "Bench · set 3 of 4", prescription: nil,
                                          restEndsAt: nil, updatedAt: now)
        let inputs = FaceInputs(ledger: [], phone: nil, goals: goals, steps: .unknown, stepsEverRead: false,
                                workout: workout)
        let entries = FaceTimeline.entries(now: now, calendar: calendar, locale: locale, inputs: inputs)
        let expiry = now.addingTimeInterval(WorkoutFaceSnapshot.maxAge + 1)
        let entry = entries.first { $0.date == expiry }
        XCTAssertNotNil(entry, "an entry just past maxAge, after midnight too")
        XCTAssertEqual(entry?.state.mode, .day)
        XCTAssertEqual(entries.last?.date, expiry, "the timeline runs to the expiry")
        XCTAssertEqual(entries.first?.state.mode, .workout)
    }

    func testTheRefreshIsHalfAnHourAtMostAndNeverImmediate() {
        let now = date(12, 29, 8)
        XCTAssertEqual(FaceTimeline.refreshDate(now: now, lastEntry: date(12, 30, 0)), now.addingTimeInterval(1_800),
                       "a day-long timeline still reloads in half an hour, so the steps line moves")
        XCTAssertEqual(FaceTimeline.refreshDate(now: now, lastEntry: now.addingTimeInterval(600)),
                       now.addingTimeInterval(600))
        XCTAssertEqual(FaceTimeline.refreshDate(now: now, lastEntry: now), now.addingTimeInterval(60),
                       "never a reload loop")
        XCTAssertEqual(FaceTimeline.refreshDate(now: now, lastEntry: nil), now.addingTimeInterval(1_800))
    }
}
