import XCTest
@testable import LiftFace

/// The rest countdown reads "01:12" on both watches. The Wear build writes the
/// same digits (`RestTimer.format`): rounded, never truncated, never negative.
final class RestClockTests: XCTestCase {
    func testMinutesAndSecondsAreTwoDigitsEach() {
        XCTAssertEqual(RestClock.text(secondsLeft: 72), "01:12")
        XCTAssertEqual(RestClock.text(secondsLeft: 90), "01:30")
        XCTAssertEqual(RestClock.text(secondsLeft: 5), "00:05")
    }

    func testItRoundsLikeWearDoes() {
        XCTAssertEqual(RestClock.text(secondsLeft: 96.6), "01:37")
        XCTAssertEqual(RestClock.text(secondsLeft: 96.4), "01:36")
    }

    func testItNeverCountsUpPastZero() {
        XCTAssertEqual(RestClock.text(secondsLeft: 0), "00:00")
        XCTAssertEqual(RestClock.text(secondsLeft: -12), "00:00")
    }

    func testALongRestKeepsCountingMinutes() {
        XCTAssertEqual(RestClock.text(secondsLeft: 3_600), "60:00")
    }

    func testItIsMeasuredFromTheEndTime() {
        let end = Date(timeIntervalSince1970: 1_790_000_072)
        XCTAssertEqual(RestClock.text(until: end, now: Date(timeIntervalSince1970: 1_790_000_000)), "01:12")
        XCTAssertEqual(RestClock.text(until: end, now: end.addingTimeInterval(30)), "00:00")
    }
}

final class FaceRedrawTests: XCTestCase {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_040)   // on a minute

    func testWhileARestRunsItRedrawsOnTheNextWholeSecond() {
        let end = base.addingTimeInterval(90)
        XCTAssertEqual(FaceRedraw.next(after: base.addingTimeInterval(10.4), restEndsAt: end),
                       base.addingTimeInterval(11))
    }

    func testTheRestEndingIsARedrawOfItsOwn() {
        let end = base.addingTimeInterval(30.5)
        XCTAssertEqual(FaceRedraw.next(after: base.addingTimeInterval(30.2), restEndsAt: end), end)
    }

    func testAfterTheRestItIsOnceAMinute() {
        let end = base.addingTimeInterval(30)
        XCTAssertEqual(FaceRedraw.next(after: base.addingTimeInterval(31), restEndsAt: end),
                       base.addingTimeInterval(60))
        XCTAssertEqual(FaceRedraw.next(after: base.addingTimeInterval(31), restEndsAt: nil),
                       base.addingTimeInterval(60))
    }
}
