import LiftFace
import LiftKit
import SwiftUI

/// Where a tap on the face can go.
enum FaceDestination: Hashable {
    case log
}

/// The first screen of the watch app: the day by default, and the workout over
/// it while a session runs. A tap goes where the mode says: the food list on a
/// day, back into the workout during one.
struct LiftFaceView: View {
    @EnvironmentObject private var feed: FaceFeed
    @Binding var path: [FaceDestination]
    let openWorkout: () -> Void
    /// Bumped when a rest ends, so the countdown is not left counting up.
    @State private var restEnded = 0

    var body: some View {
        _ = restEnded
        let restEnd = feed.faceInputs(steps: .unknown).workout?.restEndsAt
        // Every minute, and whenever the feed says something changed. The rest
        // countdown draws itself from its end time between those.
        return TimelineView(.everyMinute) { context in
            let state = FaceState.make(now: max(context.date, .now), inputs: feed.faceInputs(steps: .unknown))
            Button {
                switch state.mode {
                case .day: path.append(.log)
                case .workout: openWorkout()
                }
            } label: {
                Group {
                    if state.mode == .workout, let workout = state.workout {
                        WorkoutLinesView(workout: workout, now: .now)
                    } else {
                        DayLinesView(day: state.day)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
        // Redraw the moment the rest ends, once.
        .task(id: restEnd) {
            guard let restEnd else { return }
            let wait = restEnd.timeIntervalSinceNow
            guard wait > 0 else { return }
            try? await Task.sleep(for: .seconds(wait))
            restEnded += 1
        }
    }
}
