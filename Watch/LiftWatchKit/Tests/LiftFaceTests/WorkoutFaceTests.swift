import XCTest
import LiftSync
@testable import LiftFace

final class WorkoutFaceTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 16))! }
    private let goals = DayGoals(calories: 2300, protein: 160, carbs: 167, fat: 49, steps: 10_000)

    private func inputs(workout: WorkoutFaceSnapshot?) -> FaceInputs {
        FaceInputs(ledger: [], phone: nil, goals: goals, steps: .count(100), stepsEverRead: true, workout: workout)
    }

    private func snapshot(updated: Date) -> WorkoutFaceSnapshot {
        WorkoutFaceSnapshot(title: "Bench Press · set 3 of 4", prescription: "185 x 8", restEndsAt: nil, updatedAt: updated)
    }

    func testWorkoutModeWhenALiveSnapshotExists() {
        let state = FaceState.make(now: now, calendar: calendar, locale: Locale(identifier: "en_US"),
                                   inputs: inputs(workout: snapshot(updated: now)))
        XCTAssertEqual(state.mode, .workout)
        XCTAssertEqual(state.workout?.title, "Bench Press · set 3 of 4")
        XCTAssertEqual(state.day.kcal.text, "0 of 2,300 kcal", "the day is still built, for the surfaces that show it")
    }

    func testFallsBackToDayWhenTheSessionEnds() {
        let state = FaceState.make(now: now, calendar: calendar, locale: Locale(identifier: "en_US"),
                                   inputs: inputs(workout: nil))
        XCTAssertEqual(state.mode, .day)
        XCTAssertNil(state.workout)
    }

    func testASnapshotOlderThanEightHoursIsNotLive() {
        let old = snapshot(updated: now.addingTimeInterval(-WorkoutFaceSnapshot.maxAge - 1))
        XCTAssertFalse(old.isLive(at: now))
        XCTAssertTrue(snapshot(updated: now.addingTimeInterval(-WorkoutFaceSnapshot.maxAge)).isLive(at: now))
        let state = FaceState.make(now: now, calendar: calendar, locale: Locale(identifier: "en_US"),
                                   inputs: inputs(workout: old))
        XCTAssertEqual(state.mode, .day)
    }

    func testRestingOnlyBeforeTheRestEnds() {
        var s = snapshot(updated: now)
        s.restEndsAt = now.addingTimeInterval(30)
        XCTAssertTrue(s.resting(at: now))
        XCTAssertFalse(s.resting(at: now.addingTimeInterval(30)))
    }

    func testInputsLoadFromTheStores() {
        let suite = "WorkoutFaceTests.load"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let store = FaceInputStore(defaults: defaults)
        store.setWorkout(snapshot(updated: now))
        store.recordStepsRead(count: 42, dayKey: "2026-12-29")
        let loaded = FaceInputs.load(ledger: DayLedgerStore(defaults: defaults), inputs: store, steps: .count(42))
        XCTAssertEqual(loaded.workout?.title, "Bench Press · set 3 of 4")
        XCTAssertTrue(loaded.stepsEverRead)
        XCTAssertEqual(loaded.steps, .count(42))
    }
}
