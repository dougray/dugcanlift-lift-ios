import Foundation
import SwiftData
import LiftCore

/// The smallest routine editor, Arrange and "Copy a routine in" (LIFT
/// superproject spec `2026-12-02-train-from-alpha-progression-design.md`,
/// item 28). A plan is a folder (a rotation) and a day is a routine in it.
///
/// The rules live here, with no view in them, for the reason `MacroFields`
/// does in Coach: a rule in a view's `@State` cannot be tested. A port of
/// LIFT web's `lift/routines.js` editor half.
///
/// - **Blank stays blank.** A new exercise is three sets with no targets, and
///   a cleared field is nil, never 0.
/// - **Groups go through `ExerciseGrouping`**, so no superset of one is left:
///   a removed or moved exercise leaves its superset, and both routines are
///   regrouped. Its sides (`PlanSides`) and set kinds (`RoutineSetTypes`) are
///   keyed by its own id, which a move keeps, so they go with it.
/// - **A copy** is `Routine.duplicated(name:)`, named by `copyName(_:in:)`,
///   and its side-cars are re-keyed through the id maps it returns. Nothing
///   booked travels: the copy is the lifter's own.
/// - **A routine a coach booked** (a `ScheduledSession` names it; only a
///   plan link books one) is not edited and cannot be moved into or out of.
enum RoutineEditing {

    /// Whether a coach's plan booked this routine: then its numbers are the
    /// coach's, and there is no Edit.
    @MainActor
    static func isCoachBooked(_ routineID: UUID, in context: ModelContext) -> Bool {
        let booked = FetchDescriptor<ScheduledSession>(predicate: #Predicate { $0.routineID == routineID })
        return ((try? context.fetchCount(booked)) ?? 0) > 0
    }

    /// The ids of every routine a coach booked.
    @MainActor
    static func coachBooked(in context: ModelContext) -> Set<UUID> {
        Set(((try? context.fetch(FetchDescriptor<ScheduledSession>())) ?? []).map(\.routineID))
    }

    /// A blank name keeps the old one: a rotation finds its routines by name.
    static func rename(_ routine: Routine, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { routine.name = trimmed }
    }

    /// An exercise from the picker, last, with three sets and no targets yet.
    @discardableResult
    static func addExercise(name: String, equipment: String, to routine: Routine,
                            in context: ModelContext) -> RoutineExercise {
        let exercise = RoutineExercise(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                       equipment: equipment.trimmingCharacters(in: .whitespacesAndNewlines),
                                       orderIndex: routine.orderedExercises.count)
        context.insert(exercise)
        exercise.prescribedSets = (0..<3).map { index in
            let set = RoutinePrescribedSet(orderIndex: index)
            context.insert(set)
            return set
        }
        exercise.routine = routine
        return exercise
    }

    /// Removes an exercise and what is kept beside it, numbers the rest again
    /// and regroups them.
    static func removeExercise(_ exercise: RoutineExercise, from routine: Routine,
                               setTypes: inout RoutineSetTypes, sides: inout PlanSides,
                               in context: ModelContext) {
        let setIDs = Set(exercise.orderedSets.map(\.id))
        setTypes.sweep(exerciseIDs: [exercise.id], setIDs: setIDs)
        sides.eachSide.remove(exercise.id)
        for id in setIDs { sides.sides.removeValue(forKey: id) }
        let rest = routine.orderedExercises.filter { $0.id != exercise.id }
        context.delete(exercise)
        renumber(rest)
        setTypes.write(setTypes.storedGroups(rest), to: rest)
    }

    /// Another set, after the last, with the last set's numbers to start
    /// from (none when there is none). Straight, and both sides.
    @discardableResult
    static func addSet(to exercise: RoutineExercise, in context: ModelContext) -> RoutinePrescribedSet {
        let sets = exercise.orderedSets
        let last = sets.last
        let set = RoutinePrescribedSet(orderIndex: sets.count, targetWeightKg: last?.targetWeightKg,
                                       targetReps: last?.targetReps, targetRPE: last?.targetRPE,
                                       targetDurationSec: last?.targetDurationSec,
                                       targetDistanceMeters: last?.targetDistanceMeters)
        context.insert(set)
        set.exercise = exercise
        return set
    }

    /// Removes a set and its side and kind; whichever set becomes first is
    /// straight, because there is no set before it.
    static func removeSet(_ set: RoutinePrescribedSet, from exercise: RoutineExercise,
                          setTypes: inout RoutineSetTypes, sides: inout PlanSides,
                          in context: ModelContext) {
        setTypes.sweep(exerciseIDs: [], setIDs: [set.id])
        sides.sides.removeValue(forKey: set.id)
        let rest = exercise.orderedSets.filter { $0.id != set.id }
        context.delete(set)
        for (index, remaining) in rest.enumerated() { remaining.orderIndex = index }
        if let first = rest.first { setTypes.sweep(exerciseIDs: [], setIDs: [first.id]) }
    }

    /// Moves `exercise` to position `index` of `destination` (its own routine
    /// to reorder), where `index` is counted once it has left. It leaves its
    /// superset, and both routines are regrouped.
    static func move(_ exercise: RoutineExercise, to destination: Routine, at index: Int,
                     setTypes: inout RoutineSetTypes) {
        let source = exercise.routine
        var from = source?.orderedExercises.filter { $0.id != exercise.id } ?? []
        setTypes.groups.removeValue(forKey: exercise.id)
        if source?.id == destination.id {
            from.insert(exercise, at: max(0, min(index, from.count)))
            renumber(from)
            setTypes.write(setTypes.storedGroups(from), to: from)
            return
        }
        var to = destination.orderedExercises
        to.insert(exercise, at: max(0, min(index, to.count)))
        exercise.routine = destination
        renumber(from)
        renumber(to)
        setTypes.write(setTypes.storedGroups(from), to: from)
        setTypes.write(setTypes.storedGroups(to), to: to)
    }

    /// The name a routine copied into `folder` takes: its own when no routine
    /// in that folder has it, otherwise the kit's copy name against them
    /// ("Push copy", "Push copy 2").
    static func copyName(_ name: String, in folder: String, routines: [Routine]) -> String {
        let key = folder.trimmingCharacters(in: .whitespaces).lowercased()
        let names = routines.filter { $0.folder.trimmingCharacters(in: .whitespaces).lowercased() == key }
            .map(\.name)
        let own = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = names.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == own.lowercased() }
        return !own.isEmpty && !taken ? own : CopyName.next(name, existing: names)
    }

    /// "Copy a routine in": a copy of `routine` in `folder` -- exercises,
    /// sets, set types and sides -- under new ids. Inserted, unsaved.
    @discardableResult
    static func copy(_ routine: Routine, into folder: String, routines: [Routine],
                     setTypes: inout RoutineSetTypes, sides: inout PlanSides,
                     in context: ModelContext) -> Routine {
        let made = routine.duplicated(name: copyName(routine.name, in: folder, routines: routines))
        if made.routine.modelContext == nil { context.insert(made.routine) }
        made.routine.folder = folder
        for (old, new) in made.exerciseIDs {
            if let group = setTypes.groups[old] { setTypes.groups[new] = group }
            if sides.eachSide.contains(old) { sides.eachSide.insert(new) }
        }
        for (old, new) in made.setIDs {
            if let kind = setTypes.kinds[old] { setTypes.kinds[new] = kind }
            if let side = sides.sides[old] { sides.sides[new] = side }
        }
        return made.routine
    }

    private static func renumber(_ exercises: [RoutineExercise]) {
        for (index, exercise) in exercises.enumerated() { exercise.orderIndex = index }
    }
}
