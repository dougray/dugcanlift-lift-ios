import Foundation
import LiftCore

/// What to lift next time, from what was lifted last time: double
/// progression, the rule most programmes write down.
///
/// - Every working set at last session's top weight reached the routine's
///   reps, and there were as many of them as the routine asks for: **up** one
///   step.
/// - Short, but not twice running at that weight: **the same weight again**.
/// - Short at the same weight two sessions running: **back off** about 10%,
///   rounded down to a step, and build up again.
///
/// A working set is a straight one. Drop and rest-pause sets (`SetKind`) are
/// done after a set and normally lighter or shorter by design, so they are
/// neither what the routine asks for nor what a session is judged on: a
/// routine of two straight sets and two drop sets asks for two sets, and the
/// day's drops are left out of what was lifted.
///
/// It says why, every time, in the line it gives. It is a suggestion shown
/// beside the sets, never written into them unless "Use" is tapped, and it
/// only touches sets not ticked done.
///
/// No suggestion at all where there is nothing honest to say: no rep target,
/// no earlier session of this lift, or no weight (a bodyweight lift has no
/// step to take). A routine a coach scheduled gets none either, because the
/// coach programmes those numbers and a second voice on the same set is a
/// contradiction, not help (see `ProgressionHint`).
///
/// Numbers are in the unit the lifter reads, so a step is a real plate pair:
/// 185 lb goes to 190, never to 189.6.
enum ProgressionRule {
    /// One working set as it was logged.
    struct LoggedSet: Equatable {
        var weight: Double
        var reps: Int
    }

    /// One earlier day of this lift: its working sets, newest day first.
    struct Session: Equatable {
        var date: Date
        var sets: [LoggedSet]
    }

    enum Next: Equatable {
        case up(to: Double, from: Double, reps: Int, date: Date)
        case same(Double, reps: [Int], target: Int, date: Date)
        case backOff(to: Double, from: Double, target: Int)

        var weight: Double {
            switch self {
            case let .up(to, _, _, _): to
            case let .same(weight, _, _, _): weight
            case let .backOff(to, _, _): to
            }
        }
    }

    /// `target` is the routine's reps, `setCount` how many sets it asks for,
    /// `step` the smallest change of load in the lifter's unit.
    ///
    /// `dumbbells` is the current gym's dumbbells for a dumbbell lift, nil for
    /// anything else (`Gyms`): such a lift goes up to the next dumbbell owned
    /// -- none above is the same again -- and backs off to the heaviest owned
    /// at or under 90%.
    static func next(target: Int, setCount: Int, sessions: [Session], step: Double,
                     dumbbells: [Double]? = nil) -> Next? {
        guard target > 0, step > 0,
              let last = sessions.first, let top = topWeight(last), top > 0 else { return nil }
        let atTop = last.sets.filter { $0.weight == top }
        let same = Next.same(top, reps: atTop.map(\.reps), target: target, date: last.date)

        if atTop.count >= max(setCount, 1), atTop.allSatisfy({ $0.reps >= target }) {
            if let dumbbells {
                guard let up = Gyms.nextUp(dumbbells, above: top) else { return same }
                return .up(to: up, from: top, reps: target, date: last.date)
            }
            return .up(to: rounded(top + step, to: step), from: top, reps: target, date: last.date)
        }
        if sessions.count > 1, topWeight(sessions[1]) == top,
           !sessions[1].sets.filter({ $0.weight == top }).allSatisfy({ $0.reps >= target }) {
            if let dumbbells {
                if let lighter = Gyms.backOff(dumbbells, from: top), lighter < top {
                    return .backOff(to: lighter, from: top, target: target)
                }
            } else {
                let lighter = (top * 0.9 / step).rounded(.down) * step
                if lighter > 0, lighter < top {
                    return .backOff(to: rounded(lighter, to: step), from: top, target: target)
                }
            }
        }
        return same
    }

    /// In a lighter week (`LighterWeek`), what the next-weight line says
    /// instead: about 10% under last session's top weight, with half the
    /// routine's straight sets, rounded up (`DeloadRule`). A dumbbell lift
    /// takes the heaviest dumbbell owned at or under 90%, as its back-off
    /// does. Nil where the next weight would say nothing, or the weight would
    /// not be lighter.
    struct Lighter: Equatable {
        var weight: Double
        var from: Double
        var sets: Int
        var reps: Int
    }

    static func lighter(target: Target, sessions: [Session], step: Double,
                        dumbbells: [Double]? = nil) -> Lighter? {
        guard target.reps > 0, step > 0,
              let last = sessions.first, let top = topWeight(last), top > 0 else { return nil }
        let weight: Double?
        if let dumbbells {
            weight = Gyms.backOff(dumbbells, from: top)
        } else {
            weight = DeloadRule.weight(top: top, step: step).map { rounded($0, to: step) }
        }
        guard let weight, weight > 0, weight < top else { return nil }
        return Lighter(weight: weight, from: top, sets: DeloadRule.sets(target.sets), reps: target.reps)
    }

    static func line(_ lighter: Lighter, unit: WeightUnit) -> String {
        DeloadRule.line(weight: lighter.weight, from: lighter.from, sets: lighter.sets,
                        reps: lighter.reps, unit: unit.abbreviation)
    }

    private static func topWeight(_ session: Session) -> Double? {
        session.sets.map(\.weight).max()
    }

    /// A pound weight stored as kilograms comes back as 184.99999.
    static func rounded(_ value: Double, to step: Double) -> Double {
        let hundredths = (value * 100).rounded() / 100
        let steps = (hundredths / step).rounded()
        return abs(steps * step - hundredths) < 0.01 ? steps * step : hundredths
    }

    /// Two of the smallest plate owned for a bar, which is what loading one
    /// more of them a side adds; otherwise the usual dumbbell and machine
    /// jump.
    static func step(unit: WeightUnit, bar: BarKind?, setup: PlateSetup) -> Double {
        if bar != nil,
           let smallest = setup.plates.filter({ $0.pairs > 0 && $0.weight > 0 }).map(\.weight).min() {
            return smallest * 2
        }
        return unit == .pounds ? 5 : 2.5
    }

    // MARK: - Words

    static func line(_ next: Next, unit: WeightUnit) -> String {
        let u = unit.abbreviation
        switch next {
        case let .up(to, from, reps, date):
            return String(localized: "Next: \(PlateMath.text(to)) \(u). Every set reached \(reps) at \(PlateMath.text(from)) last time (\(day(date))).")
        case let .same(weight, reps, target, date):
            let done = reps.map(String.init).joined(separator: ", ")
            return String(localized: "Next: \(PlateMath.text(weight)) \(u) again. \(done) at \(PlateMath.text(weight)) last time (\(day(date))), aiming for \(target).")
        case let .backOff(to, from, target):
            return String(localized: "Next: \(PlateMath.text(to)) \(u). Short of \(target) at \(PlateMath.text(from)) two sessions running, so back off and build up again.")
        }
    }

    private static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

// MARK: - From the store

extension ProgressionRule {
    static let enabledKey = "suggestsNextWeight"

    /// The routine exercise a logged exercise was started from, by the
    /// `routine:<exercise id>` ref `Routine.startSession` writes.
    static func routineExerciseID(_ exercise: ExerciseEntry) -> UUID? {
        guard exercise.exerciseRefID.hasPrefix("routine:") else { return nil }
        return UUID(uuidString: String(exercise.exerciseRefID.dropFirst("routine:".count)))
    }

    /// The working sets of this lift on each earlier day, newest first. A
    /// day this lift was logged a side at a time is left out: its sides are
    /// two lifts, and one number for both would be wrong for each. A set the
    /// day carries as a drop or rest-pause set (`RoutineSetTypes.loggedKinds`,
    /// read at its place in its exercise, so a first set is always straight)
    /// is not a working set.
    ///
    /// A day inside a lighter week (`skip`) is not read: it was light on purpose.
    static func sessions(of exercise: ExerciseEntry, in days: [WorkoutDay],
                         unit: WeightUnit, setTypes: RoutineSetTypes,
                         skip: (String) -> Bool = { _ in false }) -> [Session] {
        let key = ExerciseKey.make(name: exercise.name, equipment: exercise.equipment)
        return days.compactMap { day in
            guard !skip(day.dayKey) else { return nil }
            let entries = day.exercises.filter {
                $0.id != exercise.id && ExerciseKey.make(name: $0.name, equipment: $0.equipment) == key
            }
            guard !entries.flatMap(\.orderedSets).contains(where: { $0.side != nil }) else { return nil }
            let working = entries.flatMap { entry in
                entry.orderedSets.enumerated()
                    .filter { setTypes.loggedKind(of: $0.element, at: $0.offset) == nil }
                    .map(\.element)
            }
            .filter { !$0.isWarmup && $0.weightKg > 0 && $0.reps > 0 }
            .map { LoggedSet(weight: rounded(unit.fromKilograms($0.weightKg), to: 0.25), reps: $0.reps) }
            return working.isEmpty ? nil : Session(date: day.date, sets: working)
        }
    }

    /// What a routine asks of a lift: the most reps any of its straight sets
    /// asks for, and how many straight sets ask for reps.
    struct Target: Equatable {
        var reps: Int
        var sets: Int
    }

    /// The routine's straight sets only. A drop set's twelve is not the
    /// lift's target, and two drop sets after two straight ones do not make a
    /// routine of four. An exercise's first set is always straight
    /// (`SetKind.at`), so a top set followed only by drops asks for one set,
    /// as a one-set routine always has. None when no straight set has a rep
    /// target: a drop set's reps are no measure of the straight weight.
    static func target(of prescribed: RoutineExercise, setTypes: RoutineSetTypes) -> Target? {
        let reps = zip(prescribed.orderedSets, setTypes.kinds(of: prescribed))
            .filter { $0.1 == nil }
            .compactMap(\.0.targetReps)
        guard let most = reps.max() else { return nil }
        return Target(reps: most, sets: reps.count)
    }

    /// The sets "Use" fills: straight working sets not ticked done whose
    /// weight is not already the one. A drop or rest-pause set keeps its own
    /// weight, and a warm-up is never one.
    static func setsToFill(in exercise: ExerciseEntry, weight: Double, unit: WeightUnit,
                           setTypes: RoutineSetTypes) -> [SetEntry] {
        let kg = unit.toKilograms(weight)
        return exercise.orderedSets.enumerated().filter { index, set in
            !set.isWarmup && set.completedAt == nil && abs(set.weightKg - kg) > 0.001
                && setTypes.loggedKind(of: set, at: index) == nil
        }
        .map(\.element)
    }
}
