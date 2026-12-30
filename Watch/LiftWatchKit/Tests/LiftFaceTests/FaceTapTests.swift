import XCTest
import LiftSync
@testable import LiftFace

/// A tap on the face goes where its mode says (the watch app reads `mode`):
/// the food list on a day, back into the workout during one.
final class FaceTapTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func inputs(workout: WorkoutFaceSnapshot?) -> FaceInputs {
        FaceInputs(ledger: [], phone: nil, goals: nil, steps: .unknown, stepsEverRead: false, workout: workout)
    }

    func testTapGoesWhereTheModeSays() {
        let day = FaceState.make(now: now, inputs: inputs(workout: nil))
        XCTAssertEqual(day.mode, .day)
        XCTAssertEqual(day.link, .log)
        let live = WorkoutFaceSnapshot(title: "Bench · set 1 of 3", prescription: nil, restEndsAt: nil, updatedAt: now)
        let workout = FaceState.make(now: now, inputs: inputs(workout: live))
        XCTAssertEqual(workout.mode, .workout)
        XCTAssertEqual(workout.link, .workout)
    }
}
