import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// Tape measurements in a Send to Coach link: a day's `tm`, wire code to
/// inches (SHARE-FORMAT.md "Tape measurements").
///
/// `tape-share-link.txt` and `tape-share-expected.json` were written by LIFT
/// web's encoder and copied here unchanged; Coach web and the other builds
/// check the same bytes. Never regenerate them from this app.
final class CoachShareTapeTests: XCTestCase {

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private struct Expected: Decodable {
        let r: String
        let t: String
        let days: [Day]
        struct Day: Decodable {
            let k: Int
            let date: String
            let tm: [String: Double]
            let tape: [String: Double]
            let bw: Double?
        }
    }

    private func expected() throws -> Expected {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "tape-share-expected", withExtension: "json"))
        return try JSONDecoder().decode(Expected.self, from: Data(contentsOf: url))
    }

    private func link() throws -> String {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "tape-share-link", withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - LIFT web's link, read here

    func testLiftWebsTapeLinkDecodes() throws {
        let payload = try ShareLinkCodec.decode(link: link())
        let want = try expected()
        XCTAssertEqual(payload.r, want.r)
        let withTape = payload.d.filter { $0.tm != nil }
        XCTAssertEqual(withTape.map(\.k), want.days.map(\.k))
        for (day, expectedDay) in zip(withTape, want.days) {
            XCTAssertEqual(day.tm, expectedDay.tm, "day \(expectedDay.date)")
            XCTAssertEqual(day.bw, expectedDay.bw, "day \(expectedDay.date)")
            // The backup names are the same readings under TapeSite's raw values.
            var named: [String: Double] = [:]
            for (code, inches) in day.tm ?? [:] {
                named[try XCTUnwrap(TapeSite(wireCode: code)).rawValue] = inches
            }
            XCTAssertEqual(named, expectedDay.tape, "day \(expectedDay.date)")
        }
    }

    // MARK: - This app's encoder

    /// The fixture's readings, stored as this app stores them (centimeters),
    /// on the same days counted back from today, are sent as the same inches.
    func testStoredCentimetersAreSentAsTheFixturesInches() throws {
        let context = makeContext()
        let want = try expected()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let end = try XCTUnwrap(DayKey.date(from: want.t))
        var rows: [TapeMeasurement] = []
        var keys: [String: String] = [:]
        for day in want.days {
            let date = try XCTUnwrap(DayKey.date(from: day.date))
            let back = try XCTUnwrap(calendar.dateComponents([.day], from: date, to: end).day)
            let shifted = try XCTUnwrap(calendar.date(byAdding: .day, value: -back, to: today))
                .addingTimeInterval(9 * 3600)
            keys[DayKey.make(from: shifted)] = day.date
            for (name, inches) in day.tape {
                let row = TapeMeasurement(site: try XCTUnwrap(TapeSite(rawValue: name)),
                                          centimeters: TapeSite.centimeters(inches: inches),
                                          recordedAt: shifted)
                context.insert(row)
                rows.append(row)
            }
        }
        try context.save()

        let snapshot = CoachShare.Snapshot(days: [], food: [], measurements: [], tape: rows,
                                           goal: nil, unit: .kilograms)
        let payload = CoachShare.buildPayload(from: snapshot, weeks: 8, itemised: false, lastRoute: false)
        let days = try XCTUnwrap(payload["d"] as? [[String: Any]])
        let r = try XCTUnwrap(payload["r"] as? String)
        let byDate = Dictionary(uniqueKeysWithValues: want.days.map { ($0.date, $0) })
        XCTAssertEqual(days.count, want.days.count, "a tm-only day is still a day")
        for day in days {
            let k = try XCTUnwrap(day["k"] as? Int)
            let start = try XCTUnwrap(DayKey.date(from: r))
            let key = DayKey.make(from: try XCTUnwrap(calendar.date(byAdding: .day, value: k, to: start)))
            let original = try XCTUnwrap(byDate[try XCTUnwrap(keys[key])])
            XCTAssertEqual(day["tm"] as? [String: Double], original.tm, "day \(original.date)")
        }
    }

    func testCentimetersRoundToHundredthsOfAnInch() {
        let row = TapeMeasurement(site: .waist, centimeters: 81.3)
        XCTAssertEqual(CoachShare.tapeDay([row]), ["wa": 32.01])
        // And 32.01 in reads back as 81.3 cm to one decimal.
        XCTAssertEqual((TapeSite.centimeters(inches: 32.01) * 10).rounded() / 10, 81.3)
    }

    func testNothingMeasuredIsNoKeyAndJunkIsSkipped() throws {
        XCTAssertNil(CoachShare.tapeDay([]))
        let unknown = TapeMeasurement(site: .neck, centimeters: 38)
        unknown.site = "wrist"
        XCTAssertNil(CoachShare.tapeDay([unknown, TapeMeasurement(site: .hips, centimeters: 0)]))
    }

    func testTheNewestReadingOfADayWins() {
        let morning = TapeMeasurement(site: .waist, centimeters: 82,
                                      recordedAt: Date(timeIntervalSince1970: 1_796_000_000))
        let evening = TapeMeasurement(site: .waist, centimeters: 83,
                                      recordedAt: Date(timeIntervalSince1970: 1_796_030_000))
        XCTAssertEqual(CoachShare.tapeDay([evening, morning]), ["wa": TapeSite.inches(centimeters: 83)])
    }

    /// The whole link, read back by the kit's decoder: the reader every Coach
    /// build uses.
    func testTheLinkThisAppSendsCarriesTm() throws {
        let context = makeContext()
        let row = TapeMeasurement(site: .leftArm, centimeters: 37.5)
        context.insert(row)
        try context.save()
        let snapshot = CoachShare.Snapshot(days: [], food: [], measurements: [], tape: [row],
                                           goal: nil, unit: .pounds)
        let payload = try ShareLinkCodec.decode(link: CoachShare.buildLink(from: snapshot, weeks: 1,
                                                                           itemised: false, lastRoute: false))
        XCTAssertEqual(payload.d.count, 1)
        XCTAssertEqual(payload.d.first?.tm, ["la": 14.76])
    }
}
