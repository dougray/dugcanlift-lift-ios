import LiftFace
import SwiftUI

/// The workout, as lines: where the lifter is, what the set asks for, and a
/// rest countdown while one runs. The countdown is the system's own timer text
/// driven by the rest's end time, so nothing redraws each second. `.timer` counts
/// up once the end has passed, so whoever draws this redraws at the end: the
/// timeline has an entry there for a complication, and `LiftFaceView` waits for
/// it. (`Text(timerInterval:)` was tried first and did not tick in the simulator.)
struct WorkoutLinesView: View {
    let workout: WorkoutFaceSnapshot
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(workout.title)
                .font(.headline)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let prescription = workout.prescription {
                Text(prescription).font(.title3.monospacedDigit())
            }
            if let end = workout.restEndsAt, workout.resting(at: now) {
                HStack(spacing: 4) {
                    Text(FaceWords.rest)
                    Text(end, style: .timer)
                        .monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
