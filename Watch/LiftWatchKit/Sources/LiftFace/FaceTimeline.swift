import Foundation

/// The moments a complication has to redraw, so the system can be handed the
/// whole schedule at once: a face that is only right until the next push is
/// wrong most of the day.
public enum FaceTimeline {
    public struct Entry: Equatable {
        public var date: Date
        public var state: FaceState
    }

    /// Ascending and de-duplicated: now; the moment a rest ends; the moment the
    /// phone's totals become two hours old (the "as of" label appears); and the
    /// next local midnight, when the day starts over. Nothing after midnight is
    /// predicted: the phone's next push, or the next launch, will say. The two
    /// exceptions are a rest's end and a workout snapshot's expiry, which can fall
    /// after midnight: nothing else clears a countdown that would count up, and a
    /// watch app killed mid-workout can never clear its snapshot, so the entries
    /// that do have to be in the schedule.
    public static func entries(now: Date, calendar: Calendar = .current, locale: Locale = .current,
                               inputs: FaceInputs) -> [Entry] {
        // The next local midnight by calendar, never now + 86_400: the day of a
        // clock change is 23 or 25 hours long.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        let midnight = calendar.startOfDay(for: tomorrow)

        var dates: [Date] = [now]
        if let end = inputs.workout?.restEndsAt, end > now { dates.append(end) }
        if let phone = inputs.phone {
            let stale = phone.generatedAt.addingTimeInterval(DayFaceBuilder.staleAfter + 1)
            if stale > now, stale < midnight { dates.append(stale) }
        }
        if let workout = inputs.workout {
            let expiry = workout.updatedAt.addingTimeInterval(WorkoutFaceSnapshot.maxAge + 1)
            if expiry > now { dates.append(expiry) }
        }
        dates.append(midnight)

        var seen = Set<Date>()
        let ordered = dates.sorted().filter { seen.insert($0).inserted }
        return ordered.map { date in
            var at = inputs
            if let end = at.workout?.restEndsAt, end <= date { at.workout?.restEndsAt = nil }
            if date >= midnight {
                // A new day: yesterday's steps are not today's. A confident zero only
                // where a read has ever worked; otherwise the permission line stands.
                at.steps = inputs.stepsEverRead ? .count(0) : .needsPermission
            }
            return Entry(date: date, state: FaceState.make(now: date, calendar: calendar, locale: locale, inputs: at))
        }
    }

    /// When a complication asks to be reloaded: at the last entry, but never later
    /// than half an hour from now (the steps move without any push) and never
    /// sooner than a minute (a one-entry timeline must not reload in a loop).
    public static func refreshDate(now: Date, lastEntry: Date?) -> Date {
        let ceiling = now.addingTimeInterval(1_800)
        guard let lastEntry else { return ceiling }
        return min(ceiling, max(lastEntry, now.addingTimeInterval(60)))
    }
}
