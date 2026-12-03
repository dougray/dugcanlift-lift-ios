import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// The Tape measurements screen's rules (`TapeRules`): units, the latest
/// reading per site, and what saving today's fields does.
@MainActor
final class TapeRulesTests: XCTestCase {

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func row(_ site: TapeSite, _ cm: Double, _ key: String, hour: Double = 9) -> TapeMeasurement {
        let date = DayKey.date(from: key)!.addingTimeInterval(hour * 3600)
        return TapeMeasurement(site: site, centimeters: cm, recordedAt: date)
    }

    func testInchesForAPoundReaderAndCentimetersForAKilogramOne() {
        XCTAssertEqual(TapeRules.text(centimeters: 82.55, unit: .pounds), "32.5 in")
        XCTAssertEqual(TapeRules.text(centimeters: 81.3, unit: .pounds), "32.01 in")
        XCTAssertEqual(TapeRules.text(centimeters: 81.3, unit: .kilograms), "81.3 cm")
        XCTAssertEqual(TapeRules.text(centimeters: 81.26, unit: .kilograms), "81.3 cm")
        XCTAssertEqual(TapeRules.text(centimeters: 60, unit: .kilograms), "60 cm")
    }

    func testATypedValueIsStoredAsCentimeters() {
        XCTAssertEqual(TapeRules.centimeters(typed: 32.5, unit: .pounds), 82.55)
        XCTAssertEqual(TapeRules.centimeters(typed: 81.3, unit: .kilograms), 81.3)
        XCTAssertNil(TapeRules.centimeters(typed: nil, unit: .pounds))
        XCTAssertNil(TapeRules.centimeters(typed: 0, unit: .pounds))
        XCTAssertNil(TapeRules.centimeters(typed: -3, unit: .kilograms))
        XCTAssertNil(TapeRules.centimeters(typed: .infinity, unit: .kilograms))
    }

    func testLatestIsTheNewestPerSiteInSiteOrder() {
        let rows = [
            row(.waist, 84, "2026-11-01"), row(.waist, 82, "2026-11-28"),
            row(.neck, 38, "2026-11-20"), row(.leftArm, 37, "2026-11-03"),
        ]
        XCTAssertEqual(TapeRules.latest(rows), [
            .init(site: .neck, centimeters: 38, dayKey: "2026-11-20"),
            .init(site: .waist, centimeters: 82, dayKey: "2026-11-28"),
            .init(site: .leftArm, centimeters: 37, dayKey: "2026-11-03"),
        ])
    }

    func testPointsAreOneADayOldestFirstFromTheDayGiven() {
        let rows = [
            row(.waist, 84, "2026-08-01"), row(.waist, 83, "2026-11-01"),
            row(.waist, 82.5, "2026-11-28", hour: 8), row(.waist, 82, "2026-11-28", hour: 20),
            row(.hips, 99, "2026-11-28"),
        ]
        let points = TapeRules.points(rows, site: .waist, fromDay: "2026-09-01")
        XCTAssertEqual(points.map(\.dayKey), ["2026-11-01", "2026-11-28"])
        XCTAssertEqual(points.map(\.centimeters), [83, 82])
    }

    func testSavingReplacesTodaysReadingAndBlankTakesItAway() throws {
        let context = makeContext()
        let earlier = row(.waist, 84, "2026-11-01")
        context.insert(earlier)
        context.insert(row(.waist, 83, "2026-12-01"))
        context.insert(row(.hips, 99, "2026-12-01"))
        try context.save()

        var rows = try context.fetch(FetchDescriptor<TapeMeasurement>())
        TapeRules.save([.waist: 82, .neck: 38], dayKey: "2026-12-01", rows: rows, in: context)

        rows = try context.fetch(FetchDescriptor<TapeMeasurement>())
        let today = Dictionary(uniqueKeysWithValues: rows.filter { $0.dayKey == "2026-12-01" }
            .map { ($0.site, $0.centimeters) })
        XCTAssertEqual(today, ["waist": 82, "neck": 38], "hips left blank is not measured today")
        XCTAssertEqual(rows.filter { $0.dayKey == "2026-11-01" }.map(\.centimeters), [84],
                       "another day is never touched")
        XCTAssertEqual(rows.count, 3)
    }
}
