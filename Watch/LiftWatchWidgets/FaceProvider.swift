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

    func getSnapshot(in context: Context, completion: @escaping (FaceEntry) -> Void) {
        completion(FaceEntry(date: .now, state: FaceSamples.day))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FaceEntry>) -> Void) {
        let now = Date()
        // Steps are the watch app's to read (HealthKit); a complication shows none yet.
        let inputs = FaceInputs.load(ledger: DayLedgerStore(), inputs: FaceInputStore(), steps: .unknown)
        let entries = FaceTimeline.entries(now: now, inputs: inputs)
            .map { FaceEntry(date: $0.date, state: $0.state) }
        completion(Timeline(entries: entries, policy: .after(entries.last?.date ?? now.addingTimeInterval(3600))))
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
