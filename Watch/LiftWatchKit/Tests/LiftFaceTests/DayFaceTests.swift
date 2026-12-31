import XCTest
import LiftSync
@testable import LiftFace

final class DayFaceTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 16, minute: 30))! }
    private let today = "2026-12-29"

    private let goals = DayGoals(calories: 2300, protein: 160, carbs: 167, fat: 49, steps: 10_000)

    private func phone(_ kcal: Double, _ p: Double = 0, _ c: Double = 0, _ f: Double = 0,
                        day: String = "2026-12-29", at: Date? = nil) -> DayTotals {
        DayTotals(calories: kcal, protein: p, carbs: c, fat: f, dayKey: day, generatedAt: at ?? now)
    }

    private func entry(kcal: Double, grams: Double = 100, syncID: UUID? = UUID(),
                       acknowledgedAt: Date? = nil, at: Date? = nil) -> DayLedger.Entry {
        var e = DayLedger.Entry(food: WatchFood(name: "F", kcal: kcal, protein: 0, fat: 0, carbs: 0, fibre: 0),
                                grams: grams, loggedAt: at ?? now, syncID: syncID, calendar: calendar)
        e.acknowledgedAt = acknowledgedAt
        return e
    }

    private func build(ledger: [DayLedger.Entry] = [], phone: DayTotals? = nil, goals: DayGoals? = nil,
                       steps: StepsState = .unknown, now: Date? = nil) -> DayFace {
        DayFaceBuilder.build(now: now ?? self.now, calendar: calendar, locale: locale,
                             ledger: ledger, phone: phone, goals: goals, steps: steps)
    }

    func testDayModeWords() {
        let face = build(phone: phone(1420, 98, 142, 44), goals: goals)
        XCTAssertEqual(face.kcal.text, "1,420 / 2,300 kcal")
        XCTAssertEqual(face.macros.map(\.text), ["P 98/160", "C 142/167", "F 44/49"])
        XCTAssertEqual(face.lines[1], "P 98/160  C 142/167  F 44/49")
    }

    func testGoalNotSetIsTotalsOnly() {
        for g in [nil, DayGoals(calories: 0, protein: 160, carbs: 167, fat: 49, steps: 10_000)] {
            let face = build(phone: phone(1420, 98, 142, 44), goals: g)
            XCTAssertEqual(face.kcal.text, "1,420 kcal")
            XCTAssertEqual(face.lines[1], "P 98  C 142  F 44")
            XCTAssertFalse(face.lines.joined().contains(" of "))
            XCTAssertFalse(face.lines.joined().contains("/"))
        }
    }

    func testNothingLoggedTodayReadsOfAndZerosAgainstTheGoal() {
        let face = build(phone: phone(0), goals: goals)
        XCTAssertEqual(face.kcal.text, "0 of 2,300 kcal")
        XCTAssertEqual(face.lines[1], "P 0/160  C 0/167  F 0/49")
        XCTAssertEqual(build(goals: goals).kcal.text, "0 of 2,300 kcal", "no phone totals and an empty ledger")
    }

    func testOneLoggedCalorieReadsSlash() {
        XCTAssertEqual(build(phone: phone(0.5), goals: goals).kcal.text, "0 / 2,300 kcal")
    }

    func testOverGoalIsFlaggedAndStillReadsWithoutColor() {
        let face = build(phone: phone(2400, 170, 100, 49), goals: goals)
        XCTAssertTrue(face.kcal.isOver)
        XCTAssertEqual(face.kcal.text, "2,400 / 2,300 kcal")
        XCTAssertEqual(face.macros.map(\.isOver), [true, false, false], "at the goal is not over")
        XCTAssertEqual(face.macros[0].text, "P 170/160")
    }

    func testTotalsAreTruncatedLikeHome() {
        XCTAssertEqual(build(phone: phone(1420.9), goals: goals).kcal.text, "1,420 / 2,300 kcal")
    }

    func testTotalsFromAnotherDayAreIgnored() {
        let ack = now.addingTimeInterval(-60)
        let face = build(ledger: [entry(kcal: 300, acknowledgedAt: ack)],
                         phone: phone(5000, day: "2026-12-28"), goals: goals)
        XCTAssertEqual(face.kcal.text, "300 / 2,300 kcal", "the ledger alone, acknowledged entries included")
        XCTAssertNil(face.staleLabel)
    }

    func testAnUnacknowledgedFoodIsAddedToThePhoneTotal() {
        let face = build(ledger: [entry(kcal: 250)], phone: phone(1000), goals: goals)
        XCTAssertEqual(face.kcal.text, "1,250 / 2,300 kcal")
    }

    func testALibraryFoodAlwaysCounts() {
        let face = build(ledger: [entry(kcal: 80, syncID: nil)], phone: phone(1000), goals: goals)
        XCTAssertEqual(face.kcal.text, "1,080 / 2,300 kcal")
    }

    func testAnAcknowledgedFoodStaysCountedUntilTotalsNewerThanTheAckArrive() {
        let acked = now
        let food = entry(kcal: 200, acknowledgedAt: acked)
        // Totals made before the phone stored it: the food is not in them.
        XCTAssertEqual(build(ledger: [food], phone: phone(1000, at: acked.addingTimeInterval(-5)),
                             goals: goals).kcal.text, "1,200 / 2,300 kcal")
        // Totals made at the acknowledgement, or later, already include it.
        XCTAssertEqual(build(ledger: [food], phone: phone(1000, at: acked), goals: goals).kcal.text,
                       "1,000 / 2,300 kcal")
        XCTAssertEqual(build(ledger: [food], phone: phone(1000, at: acked.addingTimeInterval(5)),
                             goals: goals).kcal.text, "1,000 / 2,300 kcal")
    }

    // MARK: - Totals that name the watch foods they count

    private func phone(_ kcal: Double, counting ids: [UUID], day: String = "2026-12-29",
                       at: Date? = nil) -> DayTotals {
        DayTotals(calories: kcal, protein: 0, carbs: 0, fat: 0, dayKey: day,
                  generatedAt: at ?? now, watchFoodIDs: ids)
    }

    func testTotalsThatArriveBeforeTheAcknowledgementDoNotCountTheFoodTwice() {
        let id = UUID()
        let food = entry(kcal: 200, syncID: id)   // the acknowledgement has not arrived
        let face = build(ledger: [food], phone: phone(1200, counting: [id]), goals: goals)
        XCTAssertEqual(face.kcal.text, "1,200 / 2,300 kcal")
    }

    func testTheAcknowledgementArrivingAfterwardsChangesNothing() {
        let id = UUID()
        let totals = phone(1200, counting: [id])
        var food = entry(kcal: 200, syncID: id)
        XCTAssertEqual(build(ledger: [food], phone: totals, goals: goals).kcal.text, "1,200 / 2,300 kcal")
        food.acknowledgedAt = now.addingTimeInterval(1)
        XCTAssertEqual(build(ledger: [food], phone: totals, goals: goals).kcal.text, "1,200 / 2,300 kcal")
    }

    func testAFoodTheTotalsDoNotNameIsStillCountedFromTheLedger() {
        let named = UUID()
        let face = build(ledger: [entry(kcal: 200, syncID: named), entry(kcal: 50, syncID: UUID())],
                         phone: phone(1200, counting: [named]), goals: goals)
        XCTAssertEqual(face.kcal.text, "1,250 / 2,300 kcal")
    }

    func testAnOlderPhoneWithoutTheKeyKeepsCountingByTheAcknowledgement() {
        let id = UUID()
        let face = build(ledger: [entry(kcal: 200, syncID: id)], phone: phone(1000), goals: goals)
        XCTAssertEqual(face.kcal.text, "1,200 / 2,300 kcal")
    }

    func testIdsOnTotalsFromAnotherDayAreIgnored() {
        let id = UUID()
        let face = build(ledger: [entry(kcal: 200, syncID: id)],
                         phone: phone(5000, counting: [id], day: "2026-12-28"), goals: goals)
        XCTAssertEqual(face.kcal.text, "200 / 2,300 kcal", "the ledger alone")
    }

    func testAnIdTheLedgerDoesNotHoldChangesNothing() {
        let face = build(ledger: [entry(kcal: 80, syncID: UUID())],
                         phone: phone(1000, counting: [UUID()]), goals: goals)
        XCTAssertEqual(face.kcal.text, "1,080 / 2,300 kcal")
    }

    func testALibraryFoodIsNeverNamedAndStillCounts() {
        let face = build(ledger: [entry(kcal: 80, syncID: nil)],
                         phone: phone(1000, counting: [UUID()]), goals: goals)
        XCTAssertEqual(face.kcal.text, "1,080 / 2,300 kcal")
    }

    func testStaleLabelOnlyAfterTwoHoursAndOnlyWhenPhoneTotalsAreUsed() {
        let fresh = build(phone: phone(100, at: now.addingTimeInterval(-7200)), goals: goals)
        XCTAssertNil(fresh.staleLabel, "exactly two hours is not stale")
        let stale = build(phone: phone(100, at: now.addingTimeInterval(-7201)), goals: goals)
        let label = try? XCTUnwrap(stale.staleLabel).replacingOccurrences(of: "\u{202F}", with: " ")
        XCTAssertNotNil(label?.range(of: #"^as of \d:\d\d pm$"#, options: .regularExpression), label ?? "nil")
        XCTAssertNil(build(ledger: [entry(kcal: 1)], phone: nil, goals: goals).staleLabel,
                     "no phone totals, nothing to be stale")
    }

    func testStepsLines() {
        XCTAssertEqual(build(goals: goals, steps: .count(6240)).steps, "6,240 steps")
        XCTAssertEqual(build(goals: goals, steps: .needsPermission).steps, "Steps: allow in LIFT")
        XCTAssertNil(build(goals: goals, steps: .unknown).steps)
        XCTAssertFalse(build(goals: goals, steps: .needsPermission).lines.joined().contains("0 steps"))
    }

    func testAccessibilitySpellsOutTheMacros() {
        let text = build(phone: phone(1420, 98, 142, 44), goals: goals, steps: .count(6240)).accessibilityText
        for part in ["1,420 calories of 2,300", "Protein 98 of 160 grams", "Carbs 142 of 167 grams",
                     "Fat 44 of 49 grams", "6,240 steps"] {
            XCTAssertTrue(text.contains(part), "\(part) not in: \(text)")
        }
    }

    func testNonFiniteReadsZero() {
        XCTAssertEqual(build(phone: phone(.nan, .infinity), goals: goals).kcal.text, "0 of 2,300 kcal")
    }
}
