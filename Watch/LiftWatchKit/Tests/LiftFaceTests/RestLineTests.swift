import XCTest
@testable import LiftFace

/// What the rest line of the workout face says, decided before any view draws it.
/// The app's own face ticks and reads "01:12"; a complication cannot tick, so it
/// hands the system the rest's end time to count by itself.
final class RestLineTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func snapshot(restEndsAt: Date?) -> WorkoutFaceSnapshot {
        WorkoutFaceSnapshot(title: "Bench Press · set 3 of 4", prescription: "185 x 8",
                            restEndsAt: restEndsAt, updatedAt: now)
    }

    func testTheAppsFaceReadsTheRestAsMinutesAndSeconds() {
        let face = snapshot(restEndsAt: now.addingTimeInterval(72))
        XCTAssertEqual(face.restLine(ticks: true, now: now), .clock("01:12"))
        XCTAssertEqual(face.restLine(ticks: true, now: now.addingTimeInterval(12)), .clock("01:00"))
        XCTAssertEqual(face.restLine(ticks: true, now: now.addingTimeInterval(71.6)), .clock("00:00"),
                       "rounded to the second, as Wear does")
    }

    func testTheAppsFaceStopsAtZeroAndNeverCountsUp() {
        let face = snapshot(restEndsAt: now.addingTimeInterval(72))
        XCTAssertEqual(face.restLine(ticks: true, now: now.addingTimeInterval(72)), .clock("00:00"))
        XCTAssertEqual(face.restLine(ticks: true, now: now.addingTimeInterval(200)), .clock("00:00"))
    }

    func testAComplicationHandsTheSystemTheEndTimeAndFormatsNothing() {
        let end = now.addingTimeInterval(72)
        let face = snapshot(restEndsAt: end)
        XCTAssertEqual(face.restLine(ticks: false, now: now), .systemTimer(until: end))
        XCTAssertEqual(face.restLine(ticks: false, now: now.addingTimeInterval(30)), .systemTimer(until: end),
                       "the same end at any time: the system does the counting")
    }

    func testNoRestIsNoLine() {
        let face = snapshot(restEndsAt: nil)
        XCTAssertNil(face.restLine(ticks: true, now: now))
        XCTAssertNil(face.restLine(ticks: false, now: now))
    }

    /// The face's two rows agree about when a rest is there at all: `rows` draws a
    /// rest row only while the rest runs, and a row that is drawn has a line.
    func testARestRowAlwaysHasALineToDraw() {
        let end = now.addingTimeInterval(72)
        let face = snapshot(restEndsAt: end)
        for offset in [0.0, 30, 71.9] {
            let at = now.addingTimeInterval(offset)
            XCTAssertTrue(face.rows(compact: false, at: at).contains(.rest))
            XCTAssertNotNil(face.restLine(ticks: true, now: at))
        }
        XCTAssertFalse(face.rows(compact: false, at: end).contains(.rest))
    }
}
