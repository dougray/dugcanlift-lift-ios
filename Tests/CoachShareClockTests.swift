import XCTest
import LiftCore
@testable import Lift

/// A Send to Coach link says when it was made: `z`, whole seconds, and the day
/// range `r`..`t`. Two links built from the same data a moment apart used to
/// differ by that second whenever the clock ticked between them, which is what
/// made `testPlanLinkByteIdenticalWithNotesAndItems` (and its twin in
/// `PlanDayTotalsTests`) fail about two runs in a hundred. The moment is a
/// parameter now, so a test holds it still.
final class CoachShareClockTests: XCTestCase {

    private let snapshot = CoachShare.Snapshot(days: [], food: [], measurements: [], goal: nil, unit: .pounds)

    private func link(at now: Date) throws -> String {
        try CoachShare.buildLink(from: snapshot, weeks: 2, itemised: false, lastRoute: false, now: now)
    }

    private func payload(at now: Date) -> [String: Any] {
        CoachShare.buildPayload(from: snapshot, weeks: 2, itemised: false, lastRoute: false, now: now)
    }

    func testTheLinkIsStampedWithTheMomentItIsGiven() {
        let moment = Date(timeIntervalSince1970: 1_797_029_153.9)
        let built = payload(at: moment)
        XCTAssertEqual(built["z"] as? Int, 1_797_029_153, "whole seconds, truncated")
        XCTAssertEqual(built["t"] as? String, DayKey.make(from: moment))
        let first = Calendar.current.date(byAdding: .day, value: -13, to: moment).map { DayKey.make(from: $0) }
        XCTAssertEqual(built["r"] as? String, first, "the window ends on the moment's day")
    }

    func testTheSameMomentIsTheSameLinkAndAnotherSecondIsNot() throws {
        let moment = Date(timeIntervalSince1970: 1_797_029_153)
        XCTAssertEqual(try link(at: moment), try link(at: moment))
        XCTAssertNotEqual(try link(at: moment), try link(at: moment.addingTimeInterval(1)),
                          "this one second is the whole of the old flake")
        // Within the same second nothing differs, however the fraction falls.
        XCTAssertEqual(try link(at: moment), try link(at: moment.addingTimeInterval(0.9)))
    }

    func testTheClockStillDefaultsToNow() {
        let before = Int(Date.now.timeIntervalSince1970)
        let stamped = CoachShare.buildPayload(from: snapshot, weeks: 1, itemised: false, lastRoute: false)["z"] as? Int
        let after = Int(Date.now.timeIntervalSince1970)
        XCTAssertTrue((before...after).contains(try! XCTUnwrap(stamped)))
    }
}
