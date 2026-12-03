import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// The routine editor, Arrange and Copy a routine in (spec item 28), and the
/// spec's "Behavior to pin" 9: moving an exercise regroups both routines;
/// copying keeps sides and kinds under the new ids; a blank target saves as
/// blank; a coach-booked routine offers no Edit.
@MainActor
final class RoutineEditingTests: XCTestCase {

    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func routine(_ name: String, folder: String = "PPL", exercises: [String],
                         in context: ModelContext) -> Routine {
        let routine = Routine(name: name, folder: folder)
        context.insert(routine)
        for (index, exerciseName) in exercises.enumerated() {
            let exercise = RoutineExercise(name: exerciseName, equipment: "Barbell", orderIndex: index)
            context.insert(exercise)
            exercise.prescribedSets = (0..<2).map { setIndex in
                let set = RoutinePrescribedSet(orderIndex: setIndex, targetWeightKg: 50, targetReps: 8)
                context.insert(set)
                return set
            }
            exercise.routine = routine
        }
        try? context.save()
        return routine
    }

    private func names(_ routine: Routine) -> [String] { routine.orderedExercises.map(\.name) }

    func testRenameKeepsTheOldNameWhenBlank() {
        let context = makeContext()
        let push = routine("Push", exercises: ["Bench"], in: context)
        RoutineEditing.rename(push, to: "  ")
        XCTAssertEqual(push.name, "Push")
        RoutineEditing.rename(push, to: " Push A ")
        XCTAssertEqual(push.name, "Push A")
    }

    func testANewExerciseIsThreeBlankSetsLast() throws {
        let context = makeContext()
        let push = routine("Push", exercises: ["Bench"], in: context)
        RoutineEditing.addExercise(name: "Dips", equipment: "Body Only", to: push, in: context)
        try context.save()
        XCTAssertEqual(names(push), ["Bench", "Dips"])
        let dips = try XCTUnwrap(push.orderedExercises.last)
        XCTAssertEqual(dips.orderedSets.count, 3)
        for set in dips.orderedSets {
            XCTAssertNil(set.targetWeightKg)
            XCTAssertNil(set.targetReps)
            XCTAssertNil(set.targetRPE)
            XCTAssertNil(set.targetDurationSec)
            XCTAssertNil(set.targetDistanceMeters)
        }
    }

    func testABlankOrZeroFieldSavesAsBlank() {
        XCTAssertNil(PrescribedSetFields.positive(nil))
        XCTAssertNil(PrescribedSetFields.positive(0))
        XCTAssertNil(PrescribedSetFields.positive(-5))
        XCTAssertNil(PrescribedSetFields.positive(.nan))
        XCTAssertEqual(PrescribedSetFields.positive(8), 8)
        XCTAssertEqual(PrescribedSetFields.shown(WeightUnit.pounds.fromKilograms(WeightUnit.pounds.toKilograms(225))), 225)
    }

    func testAddSetStartsFromTheLastAndRemoveSetMakesTheNewFirstStraight() throws {
        let context = makeContext()
        let push = routine("Push", exercises: ["Bench"], in: context)
        let bench = try XCTUnwrap(push.orderedExercises.first)
        let added = RoutineEditing.addSet(to: bench, in: context)
        try context.save()
        XCTAssertEqual(bench.orderedSets.count, 3)
        XCTAssertEqual(added.targetReps, 8)
        XCTAssertEqual(added.orderIndex, 2)

        var setTypes = RoutineSetTypes()
        var sides = PlanSides()
        let second = bench.orderedSets[1]
        setTypes.kinds[second.id] = .drop
        sides.sides[bench.orderedSets[0].id] = .left
        RoutineEditing.removeSet(bench.orderedSets[0], from: bench, setTypes: &setTypes, sides: &sides,
                                 in: context)
        try context.save()
        XCTAssertEqual(bench.orderedSets.map(\.orderIndex), [0, 1])
        XCTAssertEqual(bench.orderedSets.first?.id, second.id)
        XCTAssertNil(setTypes.kinds[second.id], "A first set has no set before it to drop from")
        XCTAssertTrue(sides.sides.isEmpty)
    }

    func testRemovingAnExerciseRegroupsWhatIsLeft() throws {
        let context = makeContext()
        let push = routine("Push", exercises: ["Bench", "Fly", "Dips"], in: context)
        var setTypes = RoutineSetTypes()
        var sides = PlanSides()
        setTypes.write([1, 1, nil], to: push.orderedExercises)
        let fly = push.orderedExercises[1]
        sides.eachSide.insert(fly.id)
        RoutineEditing.removeExercise(fly, from: push, setTypes: &setTypes, sides: &sides, in: context)
        try context.save()
        XCTAssertEqual(names(push), ["Bench", "Dips"])
        XCTAssertEqual(push.orderedExercises.map(\.orderIndex), [0, 1])
        XCTAssertEqual(setTypes.storedGroups(push.orderedExercises), [nil, nil], "No superset of one")
        XCTAssertTrue(sides.eachSide.isEmpty)
    }

    func testMovingAnExerciseRegroupsBothRoutinesAndKeepsItsSidesAndKinds() throws {
        let context = makeContext()
        let push = routine("Push", exercises: ["Bench", "Fly", "Dips"], in: context)
        let pull = routine("Pull", exercises: ["Row", "Curl"], in: context)
        var setTypes = RoutineSetTypes()
        setTypes.write([1, 1, nil], to: push.orderedExercises)
        setTypes.write([1, 1], to: pull.orderedExercises)
        let fly = push.orderedExercises[1]
        let flyDrop = fly.orderedSets[1]
        setTypes.kinds[flyDrop.id] = .drop

        RoutineEditing.move(fly, to: pull, at: 1, setTypes: &setTypes)
        try context.save()
        XCTAssertEqual(names(push), ["Bench", "Dips"])
        XCTAssertEqual(names(pull), ["Row", "Fly", "Curl"])
        XCTAssertEqual(push.orderedExercises.map(\.orderIndex), [0, 1])
        XCTAssertEqual(pull.orderedExercises.map(\.orderIndex), [0, 1, 2])
        XCTAssertEqual(setTypes.storedGroups(push.orderedExercises), [nil, nil], "Bench is no superset of one")
        XCTAssertEqual(setTypes.storedGroups(pull.orderedExercises), [nil, nil, nil],
                       "Fly left its superset and split Row from Curl")
        XCTAssertEqual(setTypes.kinds[flyDrop.id], .drop, "Its set kinds go with it")
        XCTAssertEqual(fly.routine?.id, pull.id)
    }

    func testMoveUpAndDownWithinARoutine() throws {
        let context = makeContext()
        let push = routine("Push", exercises: ["Bench", "Fly", "Dips"], in: context)
        var setTypes = RoutineSetTypes()
        RoutineEditing.move(push.orderedExercises[2], to: push, at: 1, setTypes: &setTypes)
        XCTAssertEqual(names(push), ["Bench", "Dips", "Fly"])
        RoutineEditing.move(push.orderedExercises[0], to: push, at: 1, setTypes: &setTypes)
        XCTAssertEqual(names(push), ["Dips", "Bench", "Fly"])
    }

    func testCopyNameIsItsOwnWhenFreeInTheFolder() {
        let context = makeContext()
        let push = routine("Push", folder: "PPL", exercises: ["Bench"], in: context)
        let other = routine("Pull", folder: "Upper/Lower", exercises: ["Row"], in: context)
        XCTAssertEqual(RoutineEditing.copyName("Pull", in: "PPL", routines: [push, other]), "Pull")
        XCTAssertEqual(RoutineEditing.copyName("Push", in: "PPL", routines: [push, other]), "Push copy")
        let copy = routine("Push copy", folder: "PPL", exercises: ["Bench"], in: context)
        XCTAssertEqual(RoutineEditing.copyName("Push", in: "ppl", routines: [push, other, copy]), "Push copy 2")
    }

    func testACopyKeepsSidesAndKindsUnderTheNewIds() throws {
        let context = makeContext()
        let pull = routine("Pull", folder: "Upper/Lower", exercises: ["Row", "Curl"], in: context)
        var setTypes = RoutineSetTypes()
        var sides = PlanSides()
        setTypes.write([1, 1], to: pull.orderedExercises)
        let row = pull.orderedExercises[0]
        setTypes.kinds[row.orderedSets[1].id] = .restPause
        sides.eachSide.insert(row.id)
        sides.sides[row.orderedSets[1].id] = .right

        let copy = RoutineEditing.copy(pull, into: "PPL", routines: [pull], setTypes: &setTypes,
                                       sides: &sides, in: context)
        try context.save()
        XCTAssertEqual(copy.name, "Pull")
        XCTAssertEqual(copy.folder, "PPL")
        XCTAssertNotEqual(copy.id, pull.id)
        XCTAssertEqual(names(copy), ["Row", "Curl"])
        let copiedRow = copy.orderedExercises[0]
        XCTAssertNotEqual(copiedRow.id, row.id)
        XCTAssertEqual(setTypes.storedGroups(copy.orderedExercises), [1, 1])
        XCTAssertEqual(setTypes.kinds[copiedRow.orderedSets[1].id], .restPause)
        XCTAssertTrue(sides.eachSide.contains(copiedRow.id))
        XCTAssertEqual(sides.sides[copiedRow.orderedSets[1].id], .right)
        XCTAssertEqual(pull.folder, "Upper/Lower", "The original stays where it was")
    }

    func testACoachBookedRoutineOffersNoEdit() throws {
        let context = makeContext()
        let mine = routine("Mine", exercises: ["Bench"], in: context)
        let coachs = routine("Coach day", exercises: ["Squat"], in: context)
        context.insert(ScheduledSession(routineID: coachs.id, routineName: coachs.name, scheduledFor: .now,
                                        coachName: "Sam"))
        try context.save()
        XCTAssertFalse(RoutineEditing.isCoachBooked(mine.id, in: context))
        XCTAssertTrue(RoutineEditing.isCoachBooked(coachs.id, in: context))
        XCTAssertEqual(RoutineEditing.coachBooked(in: context), [coachs.id])
    }
}
