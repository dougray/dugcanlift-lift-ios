import XCTest
import LiftFace
@testable import LiftKit

/// A complication tap must never interrupt a recording or a lift, and must never
/// invent a workout that is not running.
final class WatchLinkActionTests: XCTestCase {
    func testALinkNeverInterruptsAnOutdoorRecording() {
        for link in [WatchLink.log, .workout] {
            XCTAssertEqual(WatchLinkAction.resolve(link, route: .outdoorActivity), .ignore)
        }
    }

    func testALogLinkNeverInterruptsALiftingSession() {
        XCTAssertEqual(WatchLinkAction.resolve(.log, route: .workout), .ignore)
    }

    func testAWorkoutLinkOnlySelectsTheLiveWorkout() {
        XCTAssertEqual(WatchLinkAction.resolve(.workout, route: .workout), .showWorkout)
    }

    func testALogLinkOnTheStartScreenPushesTheLog() {
        XCTAssertEqual(WatchLinkAction.resolve(.log, route: .start), .pushLog)
    }

    func testAWorkoutLinkWithNothingRunningStaysOnTheFace() {
        XCTAssertEqual(WatchLinkAction.resolve(.workout, route: .start), .ignore)
    }
}
