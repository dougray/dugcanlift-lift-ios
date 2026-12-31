import XCTest
@testable import LiftFace

final class WorkoutRowsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func snapshot(prescription: String? = "185 x 8", rest: TimeInterval? = 75) -> WorkoutFaceSnapshot {
        WorkoutFaceSnapshot(title: "Bench Press · set 3 of 4", prescription: prescription,
                            restEndsAt: rest.map { now.addingTimeInterval($0) }, updatedAt: now)
    }

    func testTheAppsFaceHasRoomForEveryRow() {
        XCTAssertEqual(snapshot().rows(compact: false, at: now), [.title, .prescription, .rest])
    }

    func testACompactSlotNeverNeedsMoreThanTwoRows() {
        XCTAssertEqual(snapshot().rows(compact: true, at: now), [.title, .prescriptionAndRest])
    }

    func testACompactSlotWithOnlyOneOfThemKeepsItOnItsOwn() {
        XCTAssertEqual(snapshot(rest: nil).rows(compact: true, at: now), [.title, .prescription])
        XCTAssertEqual(snapshot(prescription: nil).rows(compact: true, at: now), [.title, .rest])
    }

    func testAnEndedRestIsNoRow() {
        XCTAssertEqual(snapshot().rows(compact: true, at: now.addingTimeInterval(80)), [.title, .prescription])
    }
}
