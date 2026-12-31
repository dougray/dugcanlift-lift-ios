import XCTest
@testable import LiftKit

/// The workout pager keeps the page the lifter swiped to, for that workout only.
final class WorkoutPageChoiceTests: XCTestCase {
    func testANewWorkoutStartsOnTheDefaultPage() {
        var choice = WorkoutPageChoice<String>()
        let first = UUID()
        choice.observe(draftID: first)
        choice.chosen = "summary"
        choice.observe(draftID: first)
        XCTAssertEqual(choice.chosen, "summary", "the same workout keeps its page")
        choice.observe(draftID: nil)
        XCTAssertNil(choice.chosen, "finishing clears it")
        choice.observe(draftID: UUID())
        XCTAssertNil(choice.chosen)
    }

    func testAnotherWorkoutReplacingOneDirectlyClearsIt() {
        var choice = WorkoutPageChoice<String>()
        choice.observe(draftID: UUID())
        choice.chosen = "now"
        choice.observe(draftID: UUID())
        XCTAssertNil(choice.chosen)
    }

    func testAFailedRunExportLandsTheStartPagerOnTheStartPage() {
        XCTAssertEqual(StartPagerPage.landing(failedExportPending: true), .start)
        XCTAssertEqual(StartPagerPage.landing(failedExportPending: false), .face)
    }
}
