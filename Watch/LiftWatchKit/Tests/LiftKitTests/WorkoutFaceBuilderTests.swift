import XCTest
import LiftSync
import LiftFace
@testable import LiftKit

final class WorkoutFaceBuilderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func plan(_ exercises: [PlanExercise]) -> WorkoutPlan {
        WorkoutPlan(name: "Upper A", source: .coachPlan, scheduledFor: "2026-12-29", exercises: exercises)
    }

    private func sets(_ count: Int, kg: Double = 80, reps: Int = 8) -> [PrescribedSet] {
        Array(repeating: PrescribedSet(weightKg: kg, reps: reps, restSeconds: 90), count: count)
    }

    private func snapshot(draft: WorkoutDraft? = WorkoutDraft(name: "Upper A"), guided: GuidedSession? = nil,
                          rest: RestTimer = RestTimer(), unit: WeightUnit = .pounds) -> WorkoutFaceSnapshot? {
        WorkoutFaceBuilder.snapshot(draft: draft, guided: guided, rest: rest, unit: unit, rir: false, now: now)
    }

    func testPlannedTitleUsesThePositionTheAppPrints() {
        var session = GuidedSession(plan: plan([PlanExercise(name: "Bench Press", sets: sets(4))]))
        session.recordSet()
        session.recordSet()
        let face = snapshot(guided: session)
        XCTAssertEqual(face?.title, "Bench Press · set 3 of 4")
        XCTAssertEqual(face?.prescription, "176.4 x 8", "80 kg in pounds, the headline the Now screen reads")
    }

    func testAnEachSideExerciseCountsPositionsLikePositionText() {
        var session = GuidedSession(plan: plan([PlanExercise(name: "Split Squat", sets: sets(3, kg: 13.6078),
                                                             eachSide: true)]))
        for _ in 0..<2 { session.recordSet(on: session.currentSide) }
        let face = snapshot(guided: session)
        XCTAssertEqual(face?.title, "Split Squat · set 3 of 6 · L")
        XCTAssertEqual(session.positionText, "3/6 · L", "the face and the Now screen agree")
    }

    func testASupersetMemberCountsItsOwnRounds() {
        var session = GuidedSession(plan: plan([
            PlanExercise(name: "Dumbbell Press", sets: sets(3), group: 1),
            PlanExercise(name: "Cable Row", sets: sets(3), group: 1),
        ]))
        session.recordSet()   // press, round 1
        session.recordSet()   // row, round 1
        let face = snapshot(guided: session)
        XCTAssertEqual(face?.title, "Dumbbell Press · set 2 of 3")
    }

    func testFreestyleCountsTheWholeWorkoutPlusOneAndShowsTheLastSet() throws {
        var draft = WorkoutDraft(name: "Free", now: now)
        let squat = draft.addExercise(refID: "x", name: "Squat", now: now)
        let press = draft.addExercise(refID: "y", name: "Press", now: now)
        func log(_ exercise: UUID, kg: Double, at: TimeInterval) {
            let id = draft.appendSet(to: exercise, weightKg: kg, reps: 8, now: now)!
            draft.completeSet(id, at: now.addingTimeInterval(at))
        }
        log(squat, kg: 100, at: 1)
        log(squat, kg: 100, at: 2)
        log(press, kg: 83.9146, at: 3)    // 185 lb, the most recent
        let face = snapshot(draft: draft)
        XCTAssertEqual(face?.title, "Freestyle · set 4")
        XCTAssertEqual(face?.prescription, "185 x 8")
    }

    func testFreestyleTieOnTheLogTimeTakesTheLaterSetInTheList() throws {
        var draft = WorkoutDraft(name: "Free", now: now)
        let squat = draft.addExercise(refID: "x", name: "Squat", now: now)
        let press = draft.addExercise(refID: "y", name: "Press", now: now)
        let first = draft.appendSet(to: squat, weightKg: 100, reps: 8, now: now)!
        let second = draft.appendSet(to: press, weightKg: 83.9146, reps: 8, now: now)!
        // Logged in the same second: Wear's rule is list order, later first.
        draft.completeSet(first, at: now.addingTimeInterval(5))
        draft.completeSet(second, at: now.addingTimeInterval(5))
        let face = snapshot(draft: draft)
        XCTAssertEqual(face?.prescription, "185 x 8")
    }

    func testFreestyleNumbersTheNextSetFromWhatWasLoggedNotWhatWasStarted() throws {
        var draft = WorkoutDraft(name: "Free", now: now)
        let squat = draft.addExercise(refID: "x", name: "Squat", now: now)
        let done = draft.appendSet(to: squat, weightKg: 100, reps: 8, now: now)!
        draft.completeSet(done, at: now.addingTimeInterval(1))
        _ = draft.appendSet(to: squat, weightKg: 100, reps: 8, now: now)   // started, not logged
        XCTAssertEqual(snapshot(draft: draft)?.title, "Freestyle · set 2")
    }

    func testFreestyleWithNoSetHasNoSecondLine() {
        let face = snapshot()
        XCTAssertEqual(face?.title, "Freestyle · set 1")
        XCTAssertNil(face?.prescription)
    }

    func testPlanDone() {
        var session = GuidedSession(plan: plan([PlanExercise(name: "Bench Press", sets: sets(1))]))
        session.recordSet()
        let face = snapshot(guided: session)
        XCTAssertEqual(face?.title, "Plan done")
        XCTAssertNil(face?.prescription)
    }

    func testRestEndIsStartPlusIntervalOnlyWhileRunning() {
        let started = now.addingTimeInterval(-10)
        XCTAssertEqual(snapshot(rest: RestTimer(interval: 90, startedAt: started))?.restEndsAt,
                       started.addingTimeInterval(90))
        XCTAssertNil(snapshot(rest: RestTimer(interval: 90))?.restEndsAt, "not running")
        XCTAssertNil(snapshot(rest: RestTimer(interval: 90, startedAt: now.addingTimeInterval(-91)))?.restEndsAt,
                     "already over")
    }

    func testTheSnapshotCarriesTheRestEndNotSecondsLeft() throws {
        let face = try XCTUnwrap(snapshot(rest: RestTimer(interval: 90, startedAt: now)))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(face)) as? [String: Any])
        XCTAssertNotNil(json["restEndsAt"])
        for key in json.keys {
            XCTAssertFalse(key.lowercased().contains("remaining") || key.lowercased().contains("secondsleft"), key)
        }
    }

    func testTheRestLabelIsTheWordRest() {
        XCTAssertEqual(FaceWords.rest, "rest")
    }

    func testAFinishedOrAbsentDraftIsNil() {
        var finished = WorkoutDraft(name: "Done", now: now)
        finished.finish(at: now)
        XCTAssertNil(snapshot(draft: finished))
        XCTAssertNil(snapshot(draft: nil))
    }

    func testAKilogramLifterReadsKilograms() {
        let session = GuidedSession(plan: plan([PlanExercise(name: "Bench Press", sets: sets(2, kg: 60))]))
        XCTAssertEqual(snapshot(guided: session, unit: .kilograms)?.prescription, "60 x 8")
    }
}
