import Foundation

// The path from a strap or Apple Health to the numbers a run keeps and shows.
//
// Tracked and shown, never targeted: no zones, colors, thresholds or advice.
// What a run keeps is its average, its max and the source's name; the readings
// themselves are never stored. Everything here is a value or a protocol, so it
// is tested without a radio or a Health store.

/// Heart rates Apple Health holds between two instants, in beats per minute,
/// oldest first. `HealthKitManager` is the real one; tests use a list.
protocol HeartRateHistory {
    func heartRates(from: Date, to: Date) async throws -> [Int]
}

/// Apple Health's VO2 max estimates, newest first. `HealthKitManager` is the
/// real one; tests use a list. Nothing here stores anything: a run shows the
/// estimate and keeps no copy of it.
protocol VO2MaxHistory {
    /// The newest estimate whose end is at or before `date`, or nil.
    func latestVO2Max(onOrBefore date: Date) async throws -> (value: Double, date: Date)?
}

/// What the live card, the last-route card and the review say about VO2 max.
///
/// Asked once per appearance of a screen and held in its state, never from a
/// body that redraws each second. A run that ended is asked "on or before its
/// end", so an old run never shows an estimate made after it; a run in
/// progress asks for the newest. Anything that goes wrong (permission denied,
/// no estimate, a Health error, a cancelled task) is no line: nothing is
/// invented and nothing blocks Finish or the review. No model is read or
/// written after the wait -- the caller hands in a date, not a run.
enum VO2MaxLookup {
    static func line(onOrBefore date: Date, history: VO2MaxHistory,
                     locale: Locale = .current, calendar: Calendar = .current) async -> String? {
        guard let latest = try? await history.latestVO2Max(onOrBefore: date),
              !Task.isCancelled else { return nil }
        return VO2MaxText.line(value: latest.value, date: latest.date, locale: locale, calendar: calendar)
    }

    /// The date a finished run asks on or before: its end. A run with none
    /// (still recording, or a deleted model) asks nothing.
    @MainActor
    static func endDate(of activity: OutdoorActivity) -> Date? {
        guard !activity.isDeleted, activity.modelContext != nil else { return nil }
        return activity.endedAt
    }
}

/// The radio, as `ActiveRun` uses it. `HeartRateCentral` is the real one.
@MainActor
protocol HeartRateConnecting: AnyObject {
    func inRange(_ added: [AddedHeartRateDevice], within: Duration) async -> [AddedHeartRateDevice]
    func connect(_ id: UUID, allowed: [AddedHeartRateDevice]?, onReading: @escaping @MainActor (Int, Date) -> Void)
    func disconnect()
}

extension HeartRateCentral: HeartRateConnecting {}

extension LiveHeartRateSource {
    /// The name a run stores beside its figures.
    var storedName: String {
        switch self {
        case .device(_, let name): name
        case .watch: RunHeartRateFinish.watchSource
        }
    }
}

/// What a run keeps.
struct RunHeartRateRecord: Equatable {
    var averageBpm: Int
    var maxBpm: Int
    var source: String
}

enum RunHeartRateFinish {
    /// The source stored when Health, not a strap or the watch, supplied the figures.
    static let healthSource = "Health"
    /// The source stored for a run the watch measured (path B).
    static let watchSource = "Apple Watch"
    /// A summary opened within this long of the run's end asks Health again if
    /// it has no heart rate yet, or has only Health's: a watch or a Garmin
    /// syncs to Health some time after a run, so a few samples at Finish can
    /// become the whole run later. Older than this, the answer is whatever it
    /// was.
    static let requeryWindow: TimeInterval = 7 * 24 * 60 * 60

    /// What a run keeps once it ends.
    ///
    /// Live readings win, with the source's name, and Health is never asked.
    /// With none, and the setting not Off, Health is asked once for the run's
    /// own window and the figures are stored as source `Health`. A Health
    /// failure is no figures, not a failed run: the review asks again later.
    static func record(
        readings: [Int],
        sourceName: String?,
        setting: HeartRateSetting,
        history: HeartRateHistory,
        from start: Date,
        to end: Date
    ) async -> RunHeartRateRecord? {
        guard setting != .off else { return nil }
        if let live = RunHeartRateSummary.of(readings), let sourceName {
            return RunHeartRateRecord(averageBpm: live.averageBpm, maxBpm: live.maxBpm, source: sourceName)
        }
        return await fromHealth(history, from: start, to: end)
    }

    static func fromHealth(_ history: HeartRateHistory, from start: Date, to end: Date) async -> RunHeartRateRecord? {
        guard let rates = try? await history.heartRates(from: start, to: end),
              let summary = RunHeartRateSummary.of(rates.filter { $0 > 0 }) else { return nil }
        return RunHeartRateRecord(averageBpm: summary.averageBpm, maxBpm: summary.maxBpm, source: healthSource)
    }

    /// Whether a saved run should ask Health again: it ended, the setting is
    /// not Off, it ended less than seven days ago, and it has no heart rate or
    /// only figures Health gave it. A run a strap or the watch measured live is
    /// never asked again: what it heard is the run's own.
    static func shouldRequery(endedAt: Date?, hasFigures: Bool, source: String?,
                              setting: HeartRateSetting, now: Date) -> Bool {
        guard setting != .off, let endedAt else { return false }
        guard !hasFigures || source == healthSource else { return false }
        let age = now.timeIntervalSince(endedAt)
        return age < requeryWindow
    }

    /// Whether Health's new answer replaces what a run has. A run with nothing
    /// takes it; a Health-sourced run takes it when it differs, because a
    /// device that syncs after the run adds the samples Finish did not have,
    /// and Health's figures are the run's figures. The run keeps no sample
    /// count, so the figures are what is compared; an empty answer is no
    /// answer and never clears a run. A live source's figures are never
    /// replaced.
    static func replaces(_ stored: RunHeartRateRecord?, with new: RunHeartRateRecord) -> Bool {
        guard let stored else { return true }
        return stored.source == healthSource && stored != new
    }

    /// Fills a saved run's heart rate from Health when `shouldRequery` says to,
    /// and `replaces` takes the answer. True when it changed the run; the
    /// caller saves.
    ///
    /// Health answers after a wait, and the run can be deleted in the meantime
    /// (the review's Delete, or the list's): nothing is written to a model that
    /// is gone, whose task was cancelled, or whose screen no longer wants it.
    @MainActor
    @discardableResult
    static func fill(_ activity: OutdoorActivity, setting: HeartRateSetting,
                     history: HeartRateHistory, now: Date = .now,
                     isStillWanted: @MainActor () -> Bool = { true }) async -> Bool {
        guard let endedAt = activity.endedAt,
              shouldRequery(endedAt: endedAt, hasFigures: activity.averageBpm != nil || activity.maxBpm != nil,
                            source: activity.heartRateSource, setting: setting, now: now),
              let record = await fromHealth(history, from: activity.startedAt, to: endedAt) else { return false }
        guard !Task.isCancelled, isStillWanted(), !activity.isDeleted, activity.modelContext != nil,
              replaces(stored(in: activity), with: record)
        else { return false }
        apply(record, to: activity)
        return true
    }

    /// What a run has now, or nil when it has no figures.
    @MainActor
    private static func stored(in activity: OutdoorActivity) -> RunHeartRateRecord? {
        guard activity.averageBpm != nil || activity.maxBpm != nil else { return nil }
        return RunHeartRateRecord(averageBpm: activity.averageBpm ?? 0, maxBpm: activity.maxBpm ?? 0,
                                  source: activity.heartRateSource ?? "")
    }

    static func apply(_ record: RunHeartRateRecord?, to activity: OutdoorActivity) {
        guard let record else { return }
        activity.averageBpm = record.averageBpm
        activity.maxBpm = record.maxBpm
        activity.heartRateSource = record.source
    }
}

/// What the live card shows: the number (or a dash once it is stale or before
/// the first reading) and the small line under it.
struct LiveHeartRateLine: Equatable {
    var number: String
    var source: String
}

/// The words, verbatim: `142 bpm` with `from Polar H10` under it while
/// running, `Avg 141 · Max 168 bpm` with the same source line after.
enum RunHeartRateWords {
    static func live(_ bpm: Int?) -> String {
        bpm.map { "\($0) bpm" } ?? "—"
    }

    static func source(_ name: String) -> String {
        name == RunHeartRateFinish.healthSource ? String(localized: "from Health, after the run") : String(localized: "from \(name)")

    }

    /// nil unless both figures exist and are real: blank is never a zero.
    static func summary(average: Int?, max: Int?) -> String? {
        guard let average, let max, average > 0, max > 0 else { return nil }
        return String(localized: "Avg \(average) · Max \(max) bpm")
    }

    static func line(for activity: OutdoorActivity) -> (summary: String, source: String?)? {
        guard let summary = summary(average: activity.averageBpm, max: activity.maxBpm) else { return nil }
        return (summary, activity.heartRateSource.map(source))
    }
}
