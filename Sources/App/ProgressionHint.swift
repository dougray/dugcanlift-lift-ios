import SwiftUI
import SwiftData
import LiftCore

/// The next weight for an exercise started from a routine, on today's page,
/// with why (`ProgressionRule`), and "Use" to put it in the sets not yet done.
///
/// Shown only for the lifter's own routines. A routine a coach scheduled is
/// the coach's programme: the coach sets those numbers, and a second
/// suggestion on the same set would only contradict them.
struct ProgressionHint: View {
    @Environment(\.modelContext) private var context
    @AppStorage(ProgressionRule.enabledKey) private var enabled = true
    /// The current gym: its plates make a bar lift's step, and its dumbbells
    /// a dumbbell lift's (`Gyms`).
    @AppStorage(Gyms.storageKey) private var gymsData = Data()
    /// Lighter weeks: during one the line is the lighter week's, and days
    /// inside one are never read (`LighterWeek`).
    @AppStorage(LighterWeek.weeksKey) private var weeksData = Data()
    /// Which sets are drop or rest-pause, on the routine and on each logged
    /// day: those are not working sets for the rule, and "Use" leaves them be.
    @AppStorage(RoutineSetTypes.storageKey) private var setTypesData = Data()

    @Bindable var exercise: ExerciseEntry
    let unit: WeightUnit
    let bar: BarKind?
    /// Logged a side at a time: two lifts under one name, so no one number.
    let perSide: Bool

    @Query private var earlier: [WorkoutDay]

    init(exercise: ExerciseEntry, unit: WeightUnit, bar: BarKind?, perSide: Bool) {
        self.exercise = exercise
        self.unit = unit
        self.bar = bar
        self.perSide = perSide
        let before = Calendar.current.startOfDay(for: exercise.day?.date ?? .now)
        var descriptor = FetchDescriptor<WorkoutDay>(
            predicate: #Predicate { $0.date < before },
            sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 60
        _earlier = Query(descriptor)
    }

    private var target: ProgressionRule.Target? {
        guard let id = ProgressionRule.routineExerciseID(exercise) else { return nil }
        let descriptor = FetchDescriptor<RoutineExercise>(predicate: #Predicate { $0.id == id })
        guard let prescribed = try? context.fetch(descriptor).first,
              let routineID = prescribed.routine?.id else { return nil }
        let booked = FetchDescriptor<ScheduledSession>(predicate: #Predicate { $0.routineID == routineID })
        guard ((try? context.fetchCount(booked)) ?? 0) == 0 else { return nil }
        return ProgressionRule.target(of: prescribed, setTypes: setTypes)
    }

    private var setTypes: RoutineSetTypes { RoutineSetTypes.decode(setTypesData) }

    private var weeks: [LighterWeek.Week] { LighterWeek.decodeWeeks(weeksData) }

    /// What the line says: the lighter week's while one runs, otherwise the
    /// next weight. Nil where there is nothing honest to say.
    private enum Line {
        case next(ProgressionRule.Next)
        case lighter(ProgressionRule.Lighter)

        var weight: Double {
            switch self {
            case let .next(next): next.weight
            case let .lighter(lighter): lighter.weight
            }
        }
    }

    private var line: Line? {
        guard enabled, !perSide, let day = exercise.day,
              Calendar.current.isDateInToday(day.date), let target else { return nil }
        let gym = Gyms.decode(gymsData).currentGym
        let weeks = weeks
        let sessions = ProgressionRule.sessions(of: exercise, in: earlier, unit: unit, setTypes: setTypes,
                                                skip: { LighterWeek.inside(weeks, $0) })
        let step = ProgressionRule.step(unit: unit, bar: bar, setup: gym.plates(for: unit))
        let dumbbells = Gyms.isDumbbell(exercise.equipment) && !gym.dumbbells(for: unit).isEmpty
            ? gym.dumbbells(for: unit) : nil
        if LighterWeek.active(weeks, today: day.dayKey) != nil {
            return ProgressionRule.lighter(target: target, sessions: sessions, step: step, dumbbells: dumbbells)
                .map(Line.lighter)
        }
        return ProgressionRule.next(target: target.reps, setCount: target.sets, sessions: sessions,
                                    step: step, dumbbells: dumbbells).map(Line.next)
    }

    /// Straight working sets not ticked done whose weight is not already the
    /// one (`ProgressionRule.setsToFill`).
    private func open(for weight: Double) -> [SetEntry] {
        ProgressionRule.setsToFill(in: exercise, weight: weight, unit: unit, setTypes: setTypes)
    }

    var body: some View {
        if let next = line {
            VStack(alignment: .leading, spacing: 4) {
                Text(text(next))
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !open(for: next.weight).isEmpty {
                    Button("Use \(PlateMath.text(next.weight)) \(unit.abbreviation)") {
                        for set in open(for: next.weight) {
                            set.weightKg = unit.toKilograms(next.weight)
                        }
                        try? context.save()
                    }
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.accentText)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private func text(_ line: Line) -> String {
        switch line {
        case let .next(next): ProgressionRule.line(next, unit: unit)
        case let .lighter(lighter): ProgressionRule.line(lighter, unit: unit)
        }
    }
}
