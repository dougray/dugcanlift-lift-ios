import LiftFace
import SwiftUI

/// The workout, as lines: where the lifter is, what the set asks for, and a
/// rest countdown while one runs. The rows are `WorkoutFaceSnapshot.rows`: the
/// app's face draws each on its own, a compact slot (the rectangular
/// complication) draws the title on one line and the prescription and a running
/// rest side by side, so it never needs a fourth line.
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
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(workout.rows(compact: compact, at: now).enumerated()), id: \.offset) { _, row in
                switch row {
                case .title:
                    Text(workout.title)
                        .font(.headline)
                        .lineLimit(compact ? 1 : 2)
                        .minimumScaleFactor(0.8)
                case .prescription:
                    if let prescription = workout.prescription {
                        Text(prescription).font(.title3.monospacedDigit())
                    }
                case .rest:
                    restLine
                case .prescriptionAndRest:
                    HStack(spacing: 6) {
                        if let prescription = workout.prescription {
                            Text(prescription).font(.body.monospacedDigit())
                        }
                        restLine
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var restLine: some View {
        if let line = workout.restLine(ticks: ticks, now: now) {
            HStack(spacing: 4) {
                Text(FaceWords.rest)
                switch line {
                case .clock(let text): Text(text).monospacedDigit()
                case .systemTimer(let end): Text(end, style: .timer).monospacedDigit()
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}
