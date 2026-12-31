import XCTest
import LiftSync
@testable import LiftFace

final class FaceInputStoreTests: XCTestCase {
    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "FaceInputStoreTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private let goals = DayGoals(calories: 2300, protein: 160, carbs: 167, fat: 49, steps: 10_000)
    private let totals = DayTotals(calories: 1420, protein: 98, carbs: 142, fat: 44,
                                   dayKey: "2026-12-29", generatedAt: Date(timeIntervalSince1970: 1_800_000_000))

    func testContextFromADayFeedPhoneWithoutGoalsClearsThem() throws {
        let store = FaceInputStore(defaults: isolatedDefaults())
        XCTAssertTrue(store.receive(context: try DayFeedContext.adding(goals: goals, totals: totals, to: [:])))
        XCTAssertEqual(store.goals, goals)
        XCTAssertEqual(store.totals, totals)

        // The phone turned its goal off: totals still come, goals do not.
        XCTAssertTrue(store.receive(context: try DayFeedContext.adding(goals: nil, totals: totals, to: [:])))
        XCTAssertNil(store.goals)
        XCTAssertEqual(store.totals, totals)
    }

    func testContextFromAnOlderPhoneChangesNothing() throws {
        let store = FaceInputStore(defaults: isolatedDefaults())
        store.receive(context: try DayFeedContext.adding(goals: goals, totals: totals, to: [:]))
        XCTAssertFalse(store.receive(context: ["items": [], "weightUnit": "pounds"]))
        XCTAssertEqual(store.goals, goals)
        XCTAssertEqual(store.totals, totals)
    }

    func testTheSameContextTwiceReportsNoChange() throws {
        let store = FaceInputStore(defaults: isolatedDefaults())
        let context = try DayFeedContext.adding(goals: goals, totals: totals, to: [:])
        XCTAssertTrue(store.receive(context: context))
        XCTAssertFalse(store.receive(context: context))
    }

    func testItSurvivesANewInstance() throws {
        let defaults = isolatedDefaults()
        FaceInputStore(defaults: defaults).receive(context: try DayFeedContext.adding(goals: goals, totals: totals, to: [:]))
        XCTAssertEqual(FaceInputStore(defaults: defaults).totals, totals)
    }

    func testTheStepsCacheRoundTripsAndRemembersAnyRead() {
        let store = FaceInputStore(defaults: isolatedDefaults())
        XCTAssertFalse(store.stepsEverRead)
        XCTAssertNil(store.cachedSteps(todayKey: "2026-12-29"))
        store.recordStepsRead(count: 0, dayKey: "2026-12-29")
        XCTAssertTrue(store.stepsEverRead, "even a zero read counts: it worked")
        XCTAssertEqual(store.cachedSteps(todayKey: "2026-12-29"), 0)
        store.recordStepsRead(count: 6240, dayKey: "2026-12-29")
        XCTAssertEqual(store.cachedSteps(todayKey: "2026-12-29"), 6240)
        XCTAssertNil(store.cachedSteps(todayKey: "2026-12-30"), "another day's count is not today's")
        XCTAssertTrue(store.stepsEverRead)
    }
}
