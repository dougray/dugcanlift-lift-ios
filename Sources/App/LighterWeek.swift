import Foundation
import SwiftUI
import SwiftData
import LiftCore

/// Lighter weeks (deloads; LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, rule 2 and item 22).
/// The rule is LiftCore's `DeloadRule`; this is the state on this device and
/// the log read into the rule's shape.
///
/// - **State**, on this device only and not in the backup: `deloadWeeks` (the
///   last 8 `{from, to}` day keys) and `deloadSnoozedUntil`. "Start a lighter
///   week" writes `{today, today + 6}`; "End it now" sets `to` to yesterday,
///   and a week started today and ended at once is removed. "Not now" snoozes
///   14 days. The setting is "Suggest a lighter week", on by default.
/// - **A session is a day**, as `ProgressionRule` reads them. A day's best is
///   the Epley estimate of its best working set: warm-ups, drop and
///   rest-pause sets, and sets logged on one side left out.
/// - **Never a coach's session**: a lift started from a routine a coach
///   scheduled is not counted, and its next-weight line is unchanged.
/// - Days inside a lighter week are left out, here and by the next weight.
///
/// Day arithmetic goes through `DayKey` and `Calendar`, never seconds.
enum LighterWeek {
    static let enabledKey = "suggestsLighterWeek"
    static let weeksKey = "deloadWeeks"
    static let snoozeKey = "deloadSnoozedUntil"
    static let keptWeeks = 8

    struct Week: Codable, Equatable {
        var from: String
        var to: String

        func contains(_ dayKey: String) -> Bool { from <= dayKey && dayKey <= to }
    }

    // MARK: - State

    static func weeks(_ defaults: UserDefaults = .standard) -> [Week] {
        decodeWeeks(defaults.data(forKey: weeksKey) ?? Data())
    }

    static func decodeWeeks(_ data: Data) -> [Week] {
        let day = #/^\d{4}-\d{2}-\d{2}$/#
        return ((try? JSONDecoder().decode([Week].self, from: data)) ?? [])
            .filter { $0.from.wholeMatch(of: day) != nil && $0.to.wholeMatch(of: day) != nil }
    }

    static func write(_ weeks: [Week], to defaults: UserDefaults = .standard) {
        let kept = Array(weeks.suffix(keptWeeks))
        if kept.isEmpty {
            defaults.removeObject(forKey: weeksKey)
        } else if let data = try? JSONEncoder().encode(kept) {
            defaults.set(data, forKey: weeksKey)
        }
    }

    static func snoozedUntil(_ defaults: UserDefaults = .standard) -> String? {
        guard let value = defaults.string(forKey: snoozeKey),
              value.wholeMatch(of: #/^\d{4}-\d{2}-\d{2}$/#) != nil else { return nil }
        return value
    }

    /// The lighter week `today` is in, or nil.
    static func active(_ weeks: [Week], today: String) -> Week? {
        weeks.last { $0.contains(today) }
    }

    /// The newest end of any lighter week, for the 28-day gap.
    static func lastEnd(_ weeks: [Week]) -> String? { weeks.map(\.to).max() }

    static func inside(_ weeks: [Week], _ dayKey: String) -> Bool {
        weeks.contains { $0.contains(dayKey) }
    }

    static func start(today: String, in defaults: UserDefaults = .standard) {
        guard let to = DayKey.adding(days: DeloadRule.lengthDays - 1, to: today) else { return }
        var list = weeks(defaults)
        list.append(Week(from: today, to: to))
        write(list, to: defaults)
    }

    static func endNow(today: String, in defaults: UserDefaults = .standard) {
        var list = weeks(defaults)
        guard let index = list.lastIndex(where: { $0.contains(today) }) else { return }
        if list[index].from == today {
            list.remove(at: index)
        } else if let yesterday = DayKey.adding(days: -1, to: today) {
            list[index].to = yesterday
        }
        write(list, to: defaults)
    }

    static func snooze(today: String, in defaults: UserDefaults = .standard) {
        guard let until = DayKey.adding(days: DeloadRule.snoozeDays, to: today) else { return }
        defaults.set(until, forKey: snoozeKey)
    }

    /// "Lighter week until Tue, Dec 9", in the reader's own locale.
    static func untilText(_ week: Week, locale: Locale = .current) -> String {
        guard let date = DayKey.date(from: week.to) else { return String(localized: "Lighter week until \(week.to)") }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        style.locale = locale
        return String(localized: "Lighter week until \(date.formatted(style))")
    }

    // MARK: - The log, read

    /// Every lift the lifter logged up to `today`, as `DeloadRule`'s input:
    /// lifts in first-seen order newest day first, each day's best Epley in
    /// the lifter's unit. `coachExerciseIDs` are routine exercises a coach
    /// scheduled: a logged exercise started from one is not read.
    static func lifts(days: [WorkoutDay], today: String, unit: WeightUnit,
                      setTypes: RoutineSetTypes, coachExerciseIDs: Set<UUID>,
                      skip: (String) -> Bool) -> [DeloadRule.Lift] {
        var order: [String] = []
        var names: [String: String] = [:]
        var bests: [String: [String: Double]] = [:]
        let sorted = days.sorted { $0.dayKey != $1.dayKey ? $0.dayKey > $1.dayKey : $0.date > $1.date }
        for day in sorted where day.dayKey <= today && !skip(day.dayKey) {
            for exercise in day.orderedExercises {
                if let routineExercise = ProgressionRule.routineExerciseID(exercise),
                   coachExerciseIDs.contains(routineExercise) { continue }
                var best: Double?
                for (index, set) in exercise.orderedSets.enumerated() {
                    guard setTypes.loggedKind(of: set, at: index) == nil, !set.isWarmup, set.side == nil,
                          set.weightKg > 0, set.reps > 0 else { continue }
                    let weight: Double = ProgressionRule.rounded(unit.fromKilograms(set.weightKg), to: 0.25)
                    let estimate: Double = weight * (1 + Double(set.reps) / 30)
                    best = max(best ?? 0, estimate)
                }
                guard let best else { continue }
                let key = ExerciseKey.make(name: exercise.name, equipment: exercise.equipment)
                if names[key] == nil {
                    order.append(key)
                    names[key] = exercise.displayName
                }
                bests[key, default: [:]][day.dayKey] = max(bests[key]?[day.dayKey] ?? 0, best)
            }
        }
        return order.map { key in
            let byDay = bests[key] ?? [:]
            return DeloadRule.Lift(name: names[key] ?? key, sessions: byDay.keys.sorted(by: >).map {
                DeloadRule.Session(dayKey: $0, bestE1RM: byDay[$0] ?? 0)
            })
        }
    }

    /// The routine exercises of every routine a coach scheduled.
    @MainActor
    static func coachExerciseIDs(in context: ModelContext) -> Set<UUID> {
        let booked = Set(((try? context.fetch(FetchDescriptor<ScheduledSession>())) ?? []).map(\.routineID))
        guard !booked.isEmpty else { return [] }
        let routines = (try? context.fetch(FetchDescriptor<Routine>())) ?? []
        return Set(routines.filter { booked.contains($0.id) }.flatMap(\.orderedExercises).map(\.id))
    }

    /// Whether a logged exercise came from a routine a coach scheduled.
    @MainActor
    static func isCoachs(_ exercise: ExerciseEntry, in context: ModelContext) -> Bool {
        guard let id = ProgressionRule.routineExerciseID(exercise) else { return false }
        let descriptor = FetchDescriptor<RoutineExercise>(predicate: #Predicate { $0.id == id })
        guard let routineID = (try? context.fetch(descriptor).first)?.routine?.id else { return false }
        let booked = FetchDescriptor<ScheduledSession>(predicate: #Predicate { $0.routineID == routineID })
        return ((try? context.fetchCount(booked)) ?? 0) > 0
    }
}

/// "A lighter week?" at the top of Train, today only, like Up next: offered
/// when two or more of the lifter's own lifts have stopped going up, with the
/// reason said; while one runs, when it ends and `End it now`.
struct LighterWeekCard: View {
    let date: Date
    let unit: WeightUnit

    @Environment(\.modelContext) private var context
    @AppStorage(LighterWeek.enabledKey) private var enabled = true
    @AppStorage(LighterWeek.weeksKey) private var weeksData = Data()
    @AppStorage(LighterWeek.snoozeKey) private var snoozedUntil = ""
    @AppStorage(RoutineSetTypes.storageKey) private var setTypesData = Data()
    @Query(sort: \WorkoutDay.date, order: .reverse) private var days: [WorkoutDay]
    @Query private var sessions: [ScheduledSession]

    var body: some View {
        let today = DayKey.today
        if DayKey.make(from: date) == today {
            let weeks = LighterWeek.decodeWeeks(weeksData)
            if let now = LighterWeek.active(weeks, today: today) {
                LiftCard {
                    HStack(alignment: .firstTextBaseline) {
                        Text(LighterWeek.untilText(now))
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer(minLength: 8)
                        Button("End it now") { LighterWeek.endNow(today: today) }
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(Theme.accentText)
                            .frame(minHeight: 44)
                    }
                }
            } else if enabled, let offer = suggestion(today: today, weeks: weeks) {
                LiftCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(DeloadRule.title)
                            .scaledFont(size: 17, weight: .bold)
                            .foregroundStyle(Theme.textPrimary)
                        ForEach(offer.lines, id: \.self) { line in
                            Text(line)
                                .font(Theme.body)
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 20) {
                            Button("Start a lighter week") { LighterWeek.start(today: today) }
                                .foregroundStyle(Theme.accentText)
                            Button("Not now") { LighterWeek.snooze(today: today) }
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .scaledFont(size: 15, weight: .semibold)
                        .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    private func suggestion(today: String, weeks: [LighterWeek.Week]) -> DeloadRule.Suggestion? {
        let lifts = LighterWeek.lifts(days: days, today: today, unit: unit,
                                      setTypes: RoutineSetTypes.decode(setTypesData),
                                      coachExerciseIDs: sessions.isEmpty ? [] : LighterWeek.coachExerciseIDs(in: context),
                                      skip: { LighterWeek.inside(weeks, $0) })
        return DeloadRule.suggestion(lifts: lifts, today: today, lastDeloadEnd: LighterWeek.lastEnd(weeks),
                                     snoozedUntil: snoozedUntil.isEmpty ? nil : snoozedUntil)
    }
}
