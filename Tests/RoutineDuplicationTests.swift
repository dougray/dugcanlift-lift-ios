import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// Duplicate a routine (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 31, and "Behavior to pin in tests" 10): every exercise, set, side,
/// group and kind under new ids, and nothing booked or logged.
@MainActor
final class RoutineDuplicationTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "RoutineDuplicationTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    /// Push A in the Push Pull Legs folder: a superset of two each-side
    /// exercises, the second with a left set and a drop set, then a press.
    private func pushA(in context: ModelContext, defaults: UserDefaults) -> Routine {
        let routine = Routine(name: "Push A", folder: "Push Pull Legs")
        let raise = RoutineExercise(name: "Lateral Raise", equipment: "Dumbbell", orderIndex: 0, note: "slow")
        raise.prescribedSets = [RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 10, targetReps: 12)]
        let curl = RoutineExercise(name: "Single-arm Press", equipment: "Dumbbell", orderIndex: 1)
        curl.prescribedSets = [
            RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 20, targetReps: 10),
            RoutinePrescribedSet(orderIndex: 1, targetWeightKg: 20, targetReps: 10),
            RoutinePrescribedSet(orderIndex: 2, targetWeightKg: 14, targetReps: 12)
        ]
        let bench = RoutineExercise(name: "Bench Press", equipment: "Barbell", orderIndex: 2)
        bench.prescribedSets = [RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 80, targetReps: 5, targetRPE: 8)]
        routine.exercises = [raise, curl, bench]
        context.insert(routine)
        try? context.save()

        let sets = curl.orderedSets
        var sides = PlanSides()
        sides.eachSide = [raise.id, curl.id]
        sides.sides = [sets[1].id: .left]
        sides.logged = [UUID(): Prescription(eachSide: true, sets: [])]
        sides.save(to: defaults)

        var types = RoutineSetTypes()
        types.groups = [raise.id: 1, curl.id: 1]
        types.kinds = [sets[2].id: .drop]
        types.loggedGroups = [UUID(): 1]
        types.loggedKinds = [UUID(): .drop]
        types.save(to: defaults)
        return routine
    }

    func testDuplicateRoutineCopiesSidesAndTypes() throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        let original = pushA(in: context, defaults: defaults)
        let copy = RoutineDuplication.duplicate(original, name: "  Push A copy ", in: context, defaults: defaults)

        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "Push A copy", "trimmed")
        XCTAssertEqual(copy.folder, "Push Pull Legs", "the copy keeps its folder")
        let a = original.orderedExercises, b = copy.orderedExercises
        XCTAssertEqual(b.map(\.name), a.map(\.name))
        XCTAssertEqual(b.map(\.equipment), a.map(\.equipment))
        XCTAssertEqual(b.map(\.note), a.map(\.note))
        XCTAssertTrue(Set(a.map(\.id)).isDisjoint(with: b.map(\.id)))
        let aSets = a.flatMap(\.orderedSets), bSets = b.flatMap(\.orderedSets)
        XCTAssertEqual(bSets.map(\.targetWeightKg), aSets.map(\.targetWeightKg))
        XCTAssertEqual(bSets.map(\.targetReps), aSets.map(\.targetReps))
        XCTAssertEqual(bSets.map(\.targetRPE), aSets.map(\.targetRPE))
        XCTAssertTrue(Set(aSets.map(\.id)).isDisjoint(with: bSets.map(\.id)))

        let sides = PlanSides.load(from: defaults)
        XCTAssertTrue(sides.isEachSide(b[0]))
        XCTAssertTrue(sides.isEachSide(b[1]))
        XCTAssertFalse(sides.isEachSide(b[2]))
        XCTAssertEqual(b[1].orderedSets.map { sides.side(of: $0) }, [nil, .left, nil])

        let types = RoutineSetTypes.load(from: defaults)
        XCTAssertEqual(types.storedGroups(b), [1, 1, nil])
        XCTAssertEqual(types.kinds(of: b[1]), [nil, nil, .drop])
        XCTAssertEqual(ExerciseGrouping.summary(types.storedGroups(b)),
                       ExerciseGrouping.summary(types.storedGroups(a)))
    }

    /// Review focus 4, LIFT's half: the copy keeps every side and type under
    /// its own ids once the original is deleted.
    func testDuplicateKeepsSidesAndTypesAfterTheOriginalGoes() throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        let original = pushA(in: context, defaults: defaults)
        let copy = RoutineDuplication.duplicate(original, name: "Push A copy", in: context, defaults: defaults)
        let b = copy.orderedExercises

        XCTAssertTrue(RoutineRemoval.remove(original, in: context, defaults: defaults))

        let sides = PlanSides.load(from: defaults)
        XCTAssertEqual(sides.eachSide, Set([b[0].id, b[1].id]))
        XCTAssertEqual(sides.sides, [b[1].orderedSets[1].id: .left])
        let types = RoutineSetTypes.load(from: defaults)
        XCTAssertEqual(types.groups, [b[0].id: 1, b[1].id: 1])
        XCTAssertEqual(types.kinds, [b[1].orderedSets[2].id: .drop])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Routine>()), 1)
        XCTAssertEqual(copy.orderedExercises.flatMap(\.orderedSets).count, 5)
    }

    func testDeletingTheCopyLeavesTheOriginalsEntries() throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        let original = pushA(in: context, defaults: defaults)
        let before = (PlanSides.load(from: defaults), RoutineSetTypes.load(from: defaults))
        let copy = RoutineDuplication.duplicate(original, name: "Push A copy", in: context, defaults: defaults)
        XCTAssertTrue(RoutineRemoval.remove(copy, in: context, defaults: defaults))

        XCTAssertEqual(PlanSides.load(from: defaults).eachSide, before.0.eachSide)
        XCTAssertEqual(PlanSides.load(from: defaults).sides, before.0.sides)
        XCTAssertEqual(RoutineSetTypes.load(from: defaults).groups, before.1.groups)
        XCTAssertEqual(RoutineSetTypes.load(from: defaults).kinds, before.1.kinds)
    }

    func testLoggedAndBookedThingsAreNotCopied() throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        let original = pushA(in: context, defaults: defaults)
        context.insert(ScheduledSession(routineID: original.id, routineName: original.name, scheduledFor: .now))
        WatchPlanPin.save(routineID: original.id, to: defaults)
        try context.save()
        let before = (PlanSides.load(from: defaults).logged, RoutineSetTypes.load(from: defaults))

        let copy = RoutineDuplication.duplicate(original, name: "Push A copy", in: context, defaults: defaults)

        let sessions = try context.fetch(FetchDescriptor<ScheduledSession>())
        XCTAssertEqual(sessions.map(\.routineID), [original.id], "no session is booked against the copy")
        XCTAssertEqual(WatchPlanPin.load(from: defaults)?.routineID, original.id)
        XCTAssertEqual(PlanSides.load(from: defaults).logged, before.0)
        XCTAssertEqual(RoutineSetTypes.load(from: defaults).loggedGroups, before.1.loggedGroups)
        XCTAssertEqual(RoutineSetTypes.load(from: defaults).loggedKinds, before.1.loggedKinds)
        XCTAssertNotEqual(copy.id, original.id)
    }

    /// A routine with no sides or types leaves the side-cars unwritten.
    func testAPlainRoutineWritesNoSideCar() {
        let context = makeContext()
        let defaults = isolatedDefaults()
        let routine = Routine(name: "Legs")
        let squat = RoutineExercise(name: "Squat", equipment: "Barbell", orderIndex: 0)
        squat.prescribedSets = [RoutinePrescribedSet(orderIndex: 0, targetWeightKg: 100, targetReps: 5)]
        routine.exercises = [squat]
        context.insert(routine)
        RoutineDuplication.duplicate(routine, name: "Legs copy", in: context, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: PlanSides.storageKey))
        XCTAssertNil(defaults.object(forKey: RoutineSetTypes.storageKey))
    }

    func testTheNameAndTheFolderSentence() {
        let context = makeContext()
        let push = Routine(name: "Push A", folder: "Push Pull Legs")
        let taken = Routine(name: "push a copy", folder: "")
        context.insert(push)
        context.insert(taken)
        XCTAssertEqual(RoutineDuplication.suggestedName(for: push, among: [push, taken]), "Push A copy 2",
                       "every routine in every folder, ignoring case")
        XCTAssertEqual(RoutineDuplication.folderSentence("Push Pull Legs"),
                       "The copy joins the Push Pull Legs folder, so it takes a turn in its rotation.")
        XCTAssertNil(RoutineDuplication.folderSentence(""))
        XCTAssertFalse(RoutineDuplication.canDuplicate(name: "   "))
        XCTAssertTrue(RoutineDuplication.canDuplicate(name: "Push B"))
        XCTAssertEqual(RoutineDuplication.title, "Duplicate routine")
    }
}
