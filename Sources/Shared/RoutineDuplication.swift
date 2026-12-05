import Foundation
import SwiftData
import LiftCore

/// Duplicate a routine, to make a variation (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 31).
///
/// LiftKit's `Routine.duplicated(name:)` makes the copy: a new id, every
/// exercise and prescribed set as new rows with new ids, the same folder. What
/// is LIFT iPhone's own is what it keeps beside a routine, keyed by those ids:
/// each side and named sides (`PlanSides.eachSide` / `.sides`) and supersets
/// and set kinds (`RoutineSetTypes.groups` / `.kinds`). Each is re-keyed to the
/// copy's ids here, so the copy keeps them and shares no entry with its
/// original: deleting either (`RoutineRemoval`) leaves the other's whole.
///
/// **Not copied**: anything booked or logged against the routine. Scheduled
/// sessions, Up next history, the `WatchPlanPin`, logged workouts,
/// `PlanSides.logged`, `RoutineSetTypes.loggedGroups` / `.loggedKinds`.
///
/// A side-car with nothing to re-key is not written at all, so a plain
/// routine's copy leaves `UserDefaults` byte for byte as it was.
enum RoutineDuplication {

    /// The sheet's title.
    static let title = String(localized: "Duplicate routine")
    /// The button, and the action's name on the row.
    static let duplicate = String(localized: "Duplicate")

    /// The name the sheet starts with: "Push A copy", then "Push A copy 2"
    /// (`CopyName`), against every routine in every folder.
    static func suggestedName(for routine: Routine, among routines: [Routine]) -> String {
        CopyName.next(routine.name, existing: routines.map(\.name))
    }

    /// The folder sentence, only for a named folder: LIFT has no way to move a
    /// routine between folders, so the copy joins the original's rotation.
    static func folderSentence(_ folder: String) -> String? {
        folder.isEmpty ? nil : String(localized: "The copy joins the \(folder) folder, so it takes a turn in its rotation.")
    }

    /// Duplicate is offered only for a name with something in it.
    static func canDuplicate(name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Makes the copy under `name` (trimmed), re-keys the side-cars and saves.
    @discardableResult
    static func duplicate(_ routine: Routine, name: String, in context: ModelContext,
                          defaults: UserDefaults) -> Routine {
        let made = routine.duplicated(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        if made.routine.modelContext == nil { context.insert(made.routine) }
        rekey(exerciseIDs: made.exerciseIDs, setIDs: made.setIDs, defaults: defaults)
        try? context.save()
        return made.routine
    }

    /// Gives each new id what its old id has in `PlanSides` and
    /// `RoutineSetTypes`. The old entries stay: they are the original's.
    static func rekey(exerciseIDs: [UUID: UUID], setIDs: [UUID: UUID], defaults: UserDefaults) {
        var sides = PlanSides.load(from: defaults)
        var sidesChanged = false
        for (old, new) in exerciseIDs where sides.eachSide.contains(old) {
            sides.eachSide.insert(new)
            sidesChanged = true
        }
        for (old, new) in setIDs {
            if let side = sides.sides[old] {
                sides.sides[new] = side
                sidesChanged = true
            }
        }
        if sidesChanged { sides.save(to: defaults) }

        var types = RoutineSetTypes.load(from: defaults)
        var typesChanged = false
        for (old, new) in exerciseIDs {
            if let group = types.groups[old] {
                types.groups[new] = group
                typesChanged = true
            }
        }
        for (old, new) in setIDs {
            if let kind = types.kinds[old] {
                types.kinds[new] = kind
                typesChanged = true
            }
        }
        if typesChanged { types.save(to: defaults) }
    }
}
