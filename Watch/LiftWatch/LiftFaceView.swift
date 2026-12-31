import HealthKit
import LiftFace
import LiftKit
import LiftSync
import SwiftUI
import WidgetKit

/// Where a tap on the face can go.
enum FaceDestination: Hashable {
    case log
}

/// `FaceRedraw`'s moments, as a schedule for the face's `TimelineView`.
struct FaceSchedule: TimelineSchedule {
    let restEndsAt: Date?

    func entries(from startDate: Date, mode: Mode) -> Moments {
        Moments(at: startDate, restEndsAt: restEndsAt)
    }

    struct Moments: Sequence, IteratorProtocol {
        var at: Date
        let restEndsAt: Date?
        mutating func next() -> Date? {
            defer { at = FaceRedraw.next(after: at, restEndsAt: restEndsAt) }
            return at
        }
    }
}

/// The first screen of the watch app: the day by default, and the workout over
/// it while a session runs. A tap goes where the mode says: the food list on a
/// day, back into the workout during one.
struct LiftFaceView: View {
    @EnvironmentObject private var feed: FaceFeed
    @Binding var path: [FaceDestination]
    let openWorkout: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var held = StepsForDay(dayKey: "", state: .unknown)
    private let health = HKHealthStore()

    var body: some View {
        let restEnd = feed.faceInputs(steps: .unknown).workout?.restEndsAt
        // Every minute, every second while a rest runs, and at the instant it ends
        // (`FaceRedraw`), so a face that was off screen then still comes back
        // without the countdown. Also whenever the feed says something changed.
        return TimelineView(FaceSchedule(restEndsAt: restEnd)) { context in
            let steps = held.state(onDay: WireDay.key(for: max(context.date, .now)))
            let state = FaceState.make(now: max(context.date, .now), inputs: feed.faceInputs(steps: steps))
            VStack(alignment: .leading, spacing: 2) {
            Button {
                switch state.mode {
                case .day: path.append(.log)
                case .workout: openWorkout()
                }
            } label: {
                Group {
                    if state.mode == .workout, let workout = state.workout {
                        WorkoutLinesView(workout: workout, now: max(context.date, .now), ticks: true)
                    } else {
                        DayLinesView(day: state.day, showsSteps: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            if state.mode == .day { stepsLine(state.day, steps: steps) }
            }
        }
        .padding(.horizontal, 4)
        // Steps: on appear and each minute while this screen is showing, and when
        // the app comes back to the foreground. Never asks: only the button does.
        .task {
            while !Task.isCancelled {
                await refreshSteps()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshSteps() } }
        }
    }

    /// The steps line is its own row, not part of the face's button: when access
    /// is needed it is a button of its own that raises the Health sheet.
    @ViewBuilder private func stepsLine(_ day: DayFace, steps: StepsState) -> some View {
        if steps == .needsPermission {
            Button {
                Task {
                    await StepsQuery.requestAccess(store: health)
                    await refreshSteps()
                }
            } label: {
                Text(FaceWords.stepsAllow).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        } else if let line = day.steps {
            Text(line).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @MainActor private func refreshSteps() async {
        let now = Date.now
        let calendar = Calendar.current
        let todayKey = WireDay.key(for: now)
        let reading = await StepsQuery.read(store: health, now: now, calendar: calendar)
        let state = StepsResolver.state(reading, todayKey: todayKey,
                                        cache: feed.cachedSteps(todayKey: todayKey), everRead: feed.stepsEverRead)
        if case .count(let count) = state, !reading.failed {
            // Remember a count that was really read, so a failed read can show it
            // and a quiet new day can say 0.
            let changed = feed.cachedSteps(todayKey: todayKey)?.count != count
            feed.recordSteps(count: count, dayKey: todayKey)
            if changed {
                // Both: the rectangular one shows the steps line too.
                WidgetCenter.shared.reloadTimelines(ofKind: FaceKinds.steps)
                WidgetCenter.shared.reloadTimelines(ofKind: FaceKinds.today)
            }
        }
        let next = StepsForDay(dayKey: todayKey, state: state)
        if next != held { held = next }
    }
}
