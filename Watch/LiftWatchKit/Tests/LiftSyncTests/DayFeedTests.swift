import XCTest
@testable import LiftSync

final class DayFeedTests: XCTestCase {
    private let goals = DayGoals(calories: 2300, protein: 160, carbs: 167, fat: 49, steps: 10_000)
    private let totals = DayTotals(calories: 1420, protein: 98, carbs: 142, fat: 44,
                                   dayKey: "2026-12-29", generatedAt: Date(timeIntervalSince1970: 0))

    func testTheKeysAreTheDesignsAndGoalsAreAbsentWhenNil() throws {
        XCTAssertEqual(DayFeedContext.goalsKey, "dayGoals")
        XCTAssertEqual(DayFeedContext.totalsKey, "dayTotals")
        let context = try DayFeedContext.adding(goals: nil, totals: totals, to: ["weightUnit": "pounds"])
        XCTAssertNil(context["dayGoals"])
        XCTAssertNotNil(context["dayTotals"])
        XCTAssertEqual(context["weightUnit"] as? String, "pounds", "other keys are left alone")
    }

    func testRoundTrip() throws {
        let context = try DayFeedContext.adding(goals: goals, totals: totals, to: [:])
        XCTAssertEqual(DayFeedContext.goals(in: context), goals)
        XCTAssertEqual(DayFeedContext.totals(in: context), totals)
        let wire = try XCTUnwrap(context["dayTotals"] as? [String: Any])
        XCTAssertEqual(wire["generatedAt"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(wire["dayKey"] as? String, "2026-12-29")
    }

    func testAnOlderWatchStillDecodesTheSnapshotWithBothKeysPresent() throws {
        let snapshot = RecentFoodsSnapshot(items: [], generatedAt: Date(timeIntervalSince1970: 1_758_358_800))
        let context = try DayFeedContext.adding(goals: goals, totals: totals, to: snapshot.messageBody())
        XCTAssertEqual(try RecentFoodsSnapshot(messageBody: context), snapshot)
    }

    func testAnOlderPhoneOmitsBothSoBothReadNil() {
        XCTAssertNil(DayFeedContext.goals(in: ["items": []]))
        XCTAssertNil(DayFeedContext.totals(in: ["items": []]))
        XCTAssertFalse(DayFeedContext.isDayFeedPhone(["items": []]))
    }

    func testANewPhoneIsRecognizedByTheTotalsKey() throws {
        let context = try DayFeedContext.adding(goals: nil, totals: totals, to: [:])
        XCTAssertTrue(DayFeedContext.isDayFeedPhone(context))
    }

    func testMalformedValuesReadAsAbsentNeverThrow() {
        let context: [String: Any] = [
            "dayGoals": ["calories": "lots", "protein": 1, "carbs": 1, "fat": 1, "steps": 1],
            "dayTotals": "nonsense",
        ]
        XCTAssertNil(DayFeedContext.goals(in: context))
        XCTAssertNil(DayFeedContext.totals(in: context))
    }
}
