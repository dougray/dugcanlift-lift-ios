import SwiftUI
import SwiftData
import LiftCore

/// Records after a workout (LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, rule 3 and item 24):
/// the log read into LiftCore's `PersonalBests`.
///
/// Per lift, keyed **name | equipment | side**, so a left and a right are two
/// lifts. Worked out when shown and **never stored**, so editing a set or an
/// earlier day changes it. No badge, no sound, no count of records, no
/// streak, nothing sent.
enum NewBests {
    /// The lifts on `day`, in its exercise order, each with its sets that day
    /// and its sets on every earlier day that logged it. Weights in the
    /// lifter's unit. Timed and distance sets are not read; warm-ups are
    /// handed over flagged, and the rule leaves them out.
    static func lifts(on day: WorkoutDay, earlier: [WorkoutDay], unit: WeightUnit) -> [PersonalBests.Lift] {
        var order: [String] = []
        var titles: [String: String] = [:]
        var today: [String: [PersonalBests.LoggedSet]] = [:]
        for exercise in day.orderedExercises {
            for set in exercise.orderedSets where reads(set) {
                let key = self.key(exercise, set.side)
                if titles[key] == nil {
                    order.append(key)
                    titles[key] = title(exercise, set.side)
                }
                today[key, default: []].append(logged(set, unit: unit))
            }
        }
        guard !order.isEmpty else { return [] }
        let wanted = Set(order)
        var earlierDays: [String: [[PersonalBests.LoggedSet]]] = [:]
        for other in earlier where other.dayKey < day.dayKey {
            var sets: [String: [PersonalBests.LoggedSet]] = [:]
            for exercise in other.orderedExercises {
                for set in exercise.orderedSets where reads(set) {
                    let key = self.key(exercise, set.side)
                    guard wanted.contains(key) else { continue }
                    sets[key, default: []].append(logged(set, unit: unit))
                }
            }
            for (key, list) in sets { earlierDays[key, default: []].append(list) }
        }
        return order.map { key in
            PersonalBests.Lift(title: titles[key] ?? key, today: today[key] ?? [],
                               earlierDays: earlierDays[key] ?? [])
        }
    }

    static func results(on day: WorkoutDay, earlier: [WorkoutDay], unit: WeightUnit) -> [PersonalBests.Result] {
        PersonalBests.results(lifts(on: day, earlier: earlier, unit: unit), unit: unit.abbreviation)
    }

    /// "One-Arm Dumbbell Row (Dumbbell) · Left".
    static func title(_ exercise: ExerciseEntry, _ side: SetSide?) -> String {
        switch side {
        case .left: String(localized: "\(exercise.displayName) · Left")
        case .right: String(localized: "\(exercise.displayName) · Right")
        case nil: exercise.displayName
        }
    }

    private static func key(_ exercise: ExerciseEntry, _ side: SetSide?) -> String {
        ExerciseKey.make(name: exercise.name, equipment: exercise.equipment) + "|" + (side?.rawValue ?? "")
    }

    /// Weight and reps only: a timed or distance set is not a lift's record.
    private static func reads(_ set: SetEntry) -> Bool {
        set.durationSec == nil && set.distanceMeters == nil
    }

    private static func logged(_ set: SetEntry, unit: WeightUnit) -> PersonalBests.LoggedSet {
        PersonalBests.LoggedSet(weight: unit.fromKilograms(set.weightKg), reps: set.reps, isWarmup: set.isWarmup)
    }
}

/// "New bests", under a day's exercises when the day has at least one.
struct NewBestsCard: View {
    let date: Date
    let unit: WeightUnit

    @Query private var days: [WorkoutDay]
    @Query private var earlier: [WorkoutDay]

    init(date: Date, unit: WeightUnit) {
        self.date = date
        self.unit = unit
        let key = DayKey.make(from: date)
        _days = Query(filter: #Predicate<WorkoutDay> { $0.dayKey == key })
        _earlier = Query(filter: #Predicate<WorkoutDay> { $0.dayKey < key })
    }

    var body: some View {
        if let day = days.first {
            let results = NewBests.results(on: day, earlier: earlier, unit: unit)
            if !results.isEmpty {
                LiftCard(title: String(localized: "New bests")) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(results, id: \.title) { result in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.title)
                                    .scaledFont(size: 15, weight: .semibold)
                                    .foregroundStyle(Theme.textPrimary)
                                ForEach(result.lines, id: \.self) { line in
                                    Text(line)
                                        .font(Theme.detail)
                                        .foregroundStyle(Theme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
}
