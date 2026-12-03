import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// Sort for the Add Exercise picker (spec item 26), a port of LIFT web's
/// `lift/exercise-sort.js`.
final class ExerciseSortTests: XCTestCase {

    private struct Item: Equatable { let name: String; let equipment: String? }

    private let library = [
        Item(name: "Bench Press", equipment: "barbell"),
        Item(name: "Squat", equipment: "barbell"),
        Item(name: "lat Pulldown", equipment: "cable"),
        Item(name: "Lat Pulldown", equipment: "machine"),
        Item(name: "Arnold Press", equipment: "dumbbell"),
    ]

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func log(_ key: String, _ context: ModelContext, _ lifts: [(String, String?, String)]) {
        let day = WorkoutDay(date: DayKey.date(from: key)!.addingTimeInterval(12 * 3600))
        context.insert(day)
        for (index, lift) in lifts.enumerated() {
            let exercise = ExerciseEntry(exerciseRefID: lift.2, name: lift.0, orderIndex: index, equipment: lift.1)
            day.exercises.append(exercise)
            exercise.sets.append(SetEntry(orderIndex: 0, weightKg: 60, reps: 5))
        }
    }

    private func sorted(_ sort: ExerciseSort, _ context: ModelContext) throws -> [String] {
        let history = ExerciseSort.history(try context.fetch(FetchDescriptor<WorkoutDay>()))
        return sort.sorted(library, history: history, name: \.name, equipment: \.equipment)
            .map { "\($0.name)|\($0.equipment ?? "")" }
    }

    func testALiftStartedFromARoutineCountsAsRecent() throws {
        let context = makeContext()
        log("2026-12-01", context, [("Squat", "Barbell", "routine:\(UUID().uuidString)")])
        try context.save()
        XCTAssertEqual(try sorted(.recent, context).first, "Squat|barbell")
    }

    func testRecentIsNewestDayFirstThenTheLibrary() throws {
        let context = makeContext()
        log("2026-11-20", context, [("Squat", "barbell", "squat")])
        log("2026-12-01", context, [("Lat Pulldown", "Machine", "x")])
        try context.save()
        XCTAssertEqual(try sorted(.recent, context), [
            "Lat Pulldown|machine", "Squat|barbell",
            "Bench Press|barbell", "lat Pulldown|cable", "Arnold Press|dumbbell",
        ], "The machine pulldown is not the cable one")
    }

    func testMostDoneCountsDistinctDaysAndTiesGoToRecent() throws {
        let context = makeContext()
        log("2026-11-01", context, [("Bench Press", "barbell", "b"), ("Squat", "barbell", "s")])
        log("2026-11-01", context, [("Bench Press", "barbell", "b")])
        log("2026-11-05", context, [("Squat", "barbell", "s")])
        log("2026-11-10", context, [("Arnold Press", "dumbbell", "a")])
        log("2026-11-12", context, [("Lat Pulldown", "cable", "l")])
        log("2026-11-14", context, [("Lat Pulldown", "cable", "l")])
        try context.save()
        // Squat 2 days (newest 11-05), pulldown 2 days (newest 11-14), bench
        // 1 day though twice, Arnold 1 day newer than bench.
        XCTAssertEqual(try sorted(.most, context), [
            "lat Pulldown|cable", "Squat|barbell", "Arnold Press|dumbbell", "Bench Press|barbell",
            "Lat Pulldown|machine",
        ])
    }

    func testAToZIsByNameIgnoringCaseThenEquipment() throws {
        XCTAssertEqual(try sorted(.az, makeContext()), [
            "Arnold Press|dumbbell", "Bench Press|barbell", "lat Pulldown|cable", "Lat Pulldown|machine",
            "Squat|barbell",
        ])
    }

    func testAnExerciseWithNoSetsIsNotLogged() throws {
        let context = makeContext()
        let day = WorkoutDay(date: .now)
        context.insert(day)
        day.exercises.append(ExerciseEntry(exerciseRefID: "s", name: "Squat", orderIndex: 0, equipment: "barbell"))
        try context.save()
        XCTAssertTrue(ExerciseSort.history(try context.fetch(FetchDescriptor<WorkoutDay>())).isEmpty)
    }

    func testTheStoredSortFallsBackToRecent() {
        XCTAssertEqual(ExerciseSort.stored(nil), .recent)
        XCTAssertEqual(ExerciseSort.stored("junk"), .recent)
        XCTAssertEqual(ExerciseSort.stored("most"), .most)
        XCTAssertEqual(ExerciseSort.allCases.map(\.label), ["Recent", "Most done", "A to Z"])
    }
}
