import XCTest
import LiftSync
@testable import LiftFace

final class DayLedgerStoreTests: XCTestCase {
    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "LiftFaceTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private let food = WatchFood(name: "Egg", kcal: 143, protein: 12.6, fat: 9.5, carbs: 0.7, fibre: 0)

    func testRoundTripsAcrossInstances() {
        let defaults = isolatedDefaults()
        let cal = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        DayLedgerStore(defaults: defaults)
            .append(.init(food: food, grams: 50, loggedAt: now, syncID: id, calendar: cal),
                    now: now, calendar: cal)
        let again = DayLedgerStore(defaults: defaults)
        XCTAssertEqual(again.ledger.entries.count, 1)
        XCTAssertEqual(again.ledger.entries.first?.syncID, id)
        XCTAssertTrue(again.acknowledge(syncID: id, at: now))
        XCTAssertNotNil(DayLedgerStore(defaults: defaults).ledger.entries.first?.acknowledgedAt)
    }

    func testAnUnreadableEntryIsSkippedNotFatal() throws {
        let defaults = isolatedDefaults()
        let cal = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        DayLedgerStore(defaults: defaults)
            .append(.init(food: food, grams: 100, loggedAt: now, syncID: nil, calendar: cal),
                    now: now, calendar: cal)
        // Splice an entry this build cannot read in front of the good one.
        let raw = try XCTUnwrap(defaults.data(forKey: DayLedgerStore.key))
        var array = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [Any])
        array.insert(["unexpected": true], at: 0)
        defaults.set(try JSONSerialization.data(withJSONObject: array), forKey: DayLedgerStore.key)

        XCTAssertEqual(DayLedgerStore(defaults: defaults).ledger.entries.count, 1)
    }

    func testTheSuiteNameIsTheDesigns() {
        XCTAssertEqual(FaceSuite.appGroup, "group.com.dugcanlift.watch")
    }
}
