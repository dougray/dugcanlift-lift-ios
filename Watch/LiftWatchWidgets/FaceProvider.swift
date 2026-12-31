import HealthKit
import LiftFace
import LiftSync
import SwiftUI
import WidgetKit

struct FaceEntry: TimelineEntry {
    var date: Date
    var state: FaceState
}

/// Hands WidgetKit the whole schedule at once (`FaceTimeline`), read from the
/// App Group the watch app writes. A complication cannot tick, so the timeline
/// carries every moment the face changes by itself: a rest ending, the phone's
/// total going stale, midnight. The watch app reloads it whenever its inputs change.
struct FaceProvider: TimelineProvider {
    func placeholder(in context: Context) -> FaceEntry {
        FaceEntry(date: .now, state: FaceSamples.day)
    }

    /// A sample in the gallery and the face picker; the real day anywhere else, since
    /// that is what the system shows from a snapshot.
    func getSnapshot(in context: Context, completion: @escaping (FaceEntry) -> Void) {
        if context.isPreview {
            completion(FaceEntry(date: .now, state: FaceSamples.day))
            return
        }
        Task {
            let entries = await currentEntries(now: Date())
            completion(entries.first ?? FaceEntry(date: .now, state: FaceSamples.day))
        }
    }

    private func currentEntries(now: Date) async -> [FaceEntry] {
        let steps = await StepsToday.current(now: now)
        let inputs = FaceInputs.load(ledger: DayLedgerStore(), inputs: FaceInputStore(), steps: steps)
        return FaceTimeline.entries(now: now, inputs: inputs)
            .map { FaceEntry(date: $0.date, state: $0.state) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FaceEntry>) -> Void) {
        Task {
            let now = Date()
            let entries = await currentEntries(now: now)
            completion(Timeline(entries: entries,
                                policy: .after(FaceTimeline.refreshDate(now: now, lastEntry: entries.last?.date))))
        }
    }
}

/// Today's steps for a complication. It reads and never asks: the Health sheet is
/// the watch app's button, so a complication that is not allowed yet says "allow".
enum StepsToday {
    static func current(now: Date) async -> StepsState {
        let key = WireDay.key(for: now)
        let inputs = FaceInputStore()
        let reading = await StepsQuery.read(store: HKHealthStore(), now: now, calendar: .current)
        let state = StepsResolver.state(reading, todayKey: key,
                                        cache: inputs.cachedSteps(todayKey: key).map { (dayKey: key, count: $0) },
                                        everRead: inputs.stepsEverRead)
        if case .count(let count) = state, !reading.failed {
            inputs.recordStepsRead(count: count, dayKey: key)
        }
        return state
    }
}

/// Fixed sample states for the placeholder, the gallery and the previews.
enum FaceSamples {
    private static let now = Date(timeIntervalSince1970: 1_790_000_000)
    private static let goals = DayGoals(calories: 2300, protein: 160, carbs: 167, fat: 49, steps: 10_000)

    private static func totals(_ kcal: Double, at date: Date) -> DayTotals {
        DayTotals(calories: kcal, protein: 98, carbs: 142, fat: 44,
                  dayKey: WireDay.key(for: now), generatedAt: date)
    }

    private static func state(phone: DayTotals?, goals: DayGoals?, workout: WorkoutFaceSnapshot? = nil) -> FaceState {
        FaceState.make(now: now, inputs: FaceInputs(ledger: [], phone: phone, goals: goals, steps: .unknown,
                                                    stepsEverRead: false, workout: workout))
    }

    static var day: FaceState { state(phone: totals(1420, at: now), goals: goals) }
    static var stale: FaceState { state(phone: totals(1420, at: now.addingTimeInterval(-3 * 3600)), goals: goals) }
    static var goalNotSet: FaceState { state(phone: totals(1420, at: now), goals: nil) }
    static var workout: FaceState {
        state(phone: totals(1420, at: now), goals: goals,
              workout: WorkoutFaceSnapshot(title: "Bench Press · set 3 of 4", prescription: "185 x 8",
                                           restEndsAt: now.addingTimeInterval(75), updatedAt: now))
    }
    static var sampleNow: Date { now }
}
