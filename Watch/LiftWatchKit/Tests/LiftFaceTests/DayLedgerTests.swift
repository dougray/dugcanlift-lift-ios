import XCTest
import LiftSync
@testable import LiftFace

final class DayLedgerTests: XCTestCase {
    private func calendar(_ id: String = "America/New_York") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: id)!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0,
                      calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private let rice = WatchFood(name: "Rice", kcal: 89, protein: 2, fat: 1, carbs: 20, fibre: 1)

    private func entry(_ food: WatchFood? = nil, grams: Double = 100, at: Date,
                        syncID: UUID? = nil, calendar: Calendar) -> DayLedger.Entry {
        DayLedger.Entry(food: food ?? rice, grams: grams, loggedAt: at,
                        syncID: syncID, calendar: calendar)
    }

    func testEntryMacrosAreScaledFromPer100g() {
        let cal = calendar()
        let e = entry(grams: 150, at: date(2026, 12, 29, calendar: cal), calendar: cal)
        XCTAssertEqual(e.kcal, 133.5, accuracy: 0.0001)
        XCTAssertEqual(e.protein, 3, accuracy: 0.0001)
        XCTAssertEqual(e.carbs, 30, accuracy: 0.0001)
        XCTAssertEqual(e.fat, 1.5, accuracy: 0.0001)
    }

    func testTheDayKeyIsTheLocalDayNotUTC() {
        let cal = calendar()
        // 23:30 in New York on 12-29 is 04:30 UTC on 12-30.
        let e = entry(at: date(2026, 12, 29, 23, 30, calendar: cal), calendar: cal)
        XCTAssertEqual(e.dayKey, "2026-12-29")
    }

    func testKeptDayKeysAcrossTheNovemberFallBack() {
        let cal = calendar()
        // DST ended 2026-11-01 in New York: that day has 25 hours.
        let keys = DayLedger.keptDayKeys(endingAt: date(2026, 11, 5, calendar: cal), calendar: cal)
        XCTAssertEqual(keys, ["2026-10-30", "2026-10-31", "2026-11-01", "2026-11-02",
                              "2026-11-03", "2026-11-04", "2026-11-05"])
        XCTAssertEqual(Set(keys).count, 7)
    }

    func testAgingOutDropsOnlyEntriesOlderThanTheSevenDays() {
        let cal = calendar()
        let today = date(2026, 11, 5, calendar: cal)
        var ledger = DayLedger()
        ledger.append(entry(at: date(2026, 10, 29, calendar: cal), calendar: cal), now: today, calendar: cal)
        ledger.append(entry(at: date(2026, 10, 30, calendar: cal), calendar: cal), now: today, calendar: cal)
        XCTAssertEqual(ledger.entries.map(\.dayKey), ["2026-10-30"])
    }

    func testAFutureDatedEntryIsNeverAgedOut() {
        let cal = calendar()
        let today = date(2026, 11, 5, calendar: cal)
        var ledger = DayLedger()
        ledger.append(entry(at: date(2031, 1, 1, calendar: cal), calendar: cal), now: today, calendar: cal)
        ledger.append(entry(at: today, calendar: cal), now: today, calendar: cal)
        XCTAssertEqual(ledger.entries.count, 2)
    }

    func testAcknowledgeMarksAndNeverRemoves() {
        let cal = calendar()
        let now = date(2026, 12, 29, calendar: cal)
        let id = UUID()
        var ledger = DayLedger()
        ledger.append(entry(at: now, syncID: id, calendar: cal), now: now, calendar: cal)
        ledger.append(entry(at: now, syncID: nil, calendar: cal), now: now, calendar: cal)

        XCTAssertFalse(ledger.acknowledge(syncID: UUID(), at: now))
        XCTAssertTrue(ledger.acknowledge(syncID: id, at: now))
        let later = now.addingTimeInterval(60)
        XCTAssertTrue(ledger.acknowledge(syncID: id, at: later))

        XCTAssertEqual(ledger.entries.count, 2)
        XCTAssertEqual(ledger.entries.first { $0.syncID == id }?.acknowledgedAt, now,
                       "the first acknowledgement time wins")
    }

    func testEntriesOnADayReturnsOnlyThatDay() {
        let cal = calendar()
        let now = date(2026, 12, 29, calendar: cal)
        var ledger = DayLedger()
        ledger.append(entry(at: now, calendar: cal), now: now, calendar: cal)
        ledger.append(entry(at: date(2026, 12, 28, calendar: cal), calendar: cal), now: now, calendar: cal)
        XCTAssertEqual(ledger.entries(on: "2026-12-29").count, 1)
    }
}
