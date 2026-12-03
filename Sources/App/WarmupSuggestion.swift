import Foundation
import SwiftData
import LiftCore

/// Warm-ups worked out from the working weight (LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, rule 1 and item 21).
/// The ramp is LiftCore's `WarmupRamp`; this decides when an exercise gets
/// one, how this gym rounds, and what Add does.
///
/// On an exercise card, under the next-weight line, when the exercise has a
/// working weight, no warm-up yet, and "Suggest warmups" is on:
///
///     Warmups for 225 lb: 45 x 10 · 90 x 5 · 135 x 3 · 180 x 2      [Add]
///
/// - W is the heaviest of the exercise's straight working sets.
/// - Not for a lift logged a side at a time, a lift with no weight, or an
///   empty ramp. Shown for a coach's routine too: warm-ups are not
///   prescribed, and PLAN-FORMAT never sends one.
/// - `roundDown` is the current gym's: its plates and bar for a bar lift
///   (`PlateMath`, which never goes over), its dumbbells for a dumbbell lift,
///   otherwise whole steps of 5 lb or 2.5 kg.
/// - Add puts the sets before the first working set, each a warm-up and not
///   ticked done.
enum WarmupSuggestion {
    static let enabledKey = "suggestsWarmups"

    struct Suggestion: Equatable {
        let working: Double
        let steps: [WarmupRamp.Step]
        let line: String
    }

    /// The heaviest load the plates make at or under `x` on `bar`: the bar
    /// alone when nothing more fits, 0 when even the bar is too heavy.
    static func byPlates(bar: BarKind, setup: PlateSetup) -> (Double) -> Double {
        { x in
            switch PlateMath.load(total: x, bar: bar, setup: setup) {
            case let .plates(_, total, _): total
            case .justTheBar: setup.barWeight(bar)
            case .nothing, .lighterThanTheBar: 0
            }
        }
    }

    static func byDumbbells(_ owned: [Double]) -> (Double) -> Double {
        { x in Gyms.heaviest(owned, atOrUnder: x) }
    }

    static func byStep(_ step: Double) -> (Double) -> Double {
        { x in max(0, (x / step + 1e-9).rounded(.down) * step) }
    }

    /// How this lift rounds, and its bar's weight (nil for none), at `gym`.
    static func rounding(name: String, equipment: String?, gym: Gym,
                         unit: WeightUnit) -> (barWeight: Double?, roundDown: (Double) -> Double) {
        let setup = gym.plates(for: unit)
        if let bar = BarKind.of(name: name, equipment: equipment) {
            return (setup.barWeight(bar), byPlates(bar: bar, setup: setup))
        }
        if Gyms.isDumbbell(equipment) {
            return (nil, byDumbbells(gym.dumbbells(for: unit)))
        }
        return (nil, byStep(unit == .pounds ? 5 : 2.5))
    }

    /// W: the heaviest straight working set, in the lifter's unit, or nil.
    static func workingWeight(_ exercise: ExerciseEntry, unit: WeightUnit,
                              setTypes: RoutineSetTypes) -> Double? {
        exercise.orderedSets.enumerated()
            .filter { !$0.element.isWarmup && $0.element.weightKg > 0
                && setTypes.loggedKind(of: $0.element, at: $0.offset) == nil }
            .map { ProgressionRule.rounded(unit.fromKilograms($0.element.weightKg), to: 0.25) }
            .max()
    }

    /// The line for an exercise, or nil. `perSide` is whether the card shows L / R.
    static func suggestion(for exercise: ExerciseEntry, gym: Gym, unit: WeightUnit,
                           setTypes: RoutineSetTypes, perSide: Bool) -> Suggestion? {
        guard !perSide, !exercise.sets.contains(where: \.isWarmup),
              let working = workingWeight(exercise, unit: unit, setTypes: setTypes) else { return nil }
        let how = rounding(name: exercise.name, equipment: exercise.equipment, gym: gym, unit: unit)
        let steps = WarmupRamp.sets(working: working, barWeight: how.barWeight, roundDown: how.roundDown)
        guard let line = WarmupRamp.line(steps, working: working, unit: unit.abbreviation) else { return nil }
        return Suggestion(working: working, steps: steps, line: line)
    }

    /// Puts the ramp in before the first working set (the first set that is
    /// not a warm-up), each set a warm-up and not ticked done, and numbers
    /// every set again in its new order. Returns the sets added.
    @discardableResult
    static func add(_ steps: [WarmupRamp.Step], to exercise: ExerciseEntry, unit: WeightUnit) -> [SetEntry] {
        var ordered = exercise.orderedSets
        let at = ordered.firstIndex { !$0.isWarmup } ?? ordered.count
        let ramp = steps.map {
            SetEntry(orderIndex: 0, weightKg: unit.toKilograms($0.weight), reps: $0.reps, isWarmup: true)
        }
        ordered.insert(contentsOf: ramp, at: at)
        for (index, set) in ordered.enumerated() { set.orderIndex = index }
        exercise.sets.append(contentsOf: ramp)
        return ramp
    }
}
