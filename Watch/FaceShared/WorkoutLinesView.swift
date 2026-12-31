import LiftFace
import SwiftUI

/// The workout, as lines: where the lifter is, what the set asks for, and a
/// rest countdown while one runs.
///
/// The app's face passes `ticks: true` and redraws each second (`FaceRedraw`), so
/// its countdown reads "01:12", the digits Wear writes, and stops at 00:00. A
/// complication cannot tick: it gets the system's own timer text, driven by the
/// rest's end time, which counts by itself and cannot be formatted. `.timer` counts
/// up once the end has passed, so the timeline has an entry there that clears it.
/// (`Text(timerInterval:)` was tried first and did not tick in the simulator.)
struct WorkoutLinesView: View {
    let workout: WorkoutFaceSnapshot
    let now: Date
    var ticks = false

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
                    if ticks {
                        Text(RestClock.text(until: end, now: now)).monospacedDigit()
                    } else {
                        Text(end, style: .timer).monospacedDigit()
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
