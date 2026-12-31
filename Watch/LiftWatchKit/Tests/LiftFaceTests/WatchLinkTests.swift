import XCTest
@testable import LiftFace

final class WatchLinkTests: XCTestCase {
    func testTheTwoLinksRoundTrip() {
        for link in [WatchLink.log, .workout] {
            XCTAssertEqual(WatchLink(url: link.url), link)
        }
        XCTAssertEqual(WatchLink.log.url.absoluteString, "liftwatch://log")
        XCTAssertEqual(WatchLink.workout.url.absoluteString, "liftwatch://workout")
    }

    func testOtherSchemesHostsAndGarbageAreNil() {
        for text in ["https://log", "liftwatch://steps", "liftwatch://", "liftwatch:log", "dugcanlift://log",
                     "liftwatch://log/extra", "liftwatch://logs", "liftwatch://workout?x=1x", ""] {
            guard let url = URL(string: text) else { continue }
            if text == "liftwatch://workout?x=1x" { XCTAssertEqual(WatchLink(url: url), .workout, "a query is ignored"); continue }
            XCTAssertNil(WatchLink(url: url), text)
        }
    }

    func testHostIsCaseInsensitive() {
        XCTAssertEqual(WatchLink(url: URL(string: "LIFTWATCH://Log")!), .log)
        XCTAssertEqual(WatchLink(url: URL(string: "liftwatch://WORKOUT")!), .workout)
    }

    func testKindsAreTheDesignsStrings() {
        XCTAssertEqual(FaceKinds.today, "LiftToday")
        XCTAssertEqual(FaceKinds.steps, "LiftSteps")
    }
}
