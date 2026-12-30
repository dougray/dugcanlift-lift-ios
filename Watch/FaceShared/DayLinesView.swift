import LiftFace
import SwiftUI

/// The day, as lines: calories, the three macros, the "as of" label when the
/// phone's total is old, and steps. Compiled into the app and its complications,
/// so both read the same words the same way. Only system colors: a complication's
/// extension has none of the app's theme.
///
/// Over a goal is red, and the text reads the same without the red.
struct DayLinesView: View {
    let day: DayFace

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(day.kcal.text)
                .font(.headline)
                .foregroundStyle(day.kcal.isOver ? Color.red : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            macros
            if let stale = day.staleLabel {
                Text(stale).font(.caption2).foregroundStyle(.secondary)
            }
            if let steps = day.steps {
                Text(steps).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.accessibilityText)
    }

    /// One line when it fits a small watch, three short lines when it does not.
    private var macros: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { segments }
            VStack(alignment: .leading, spacing: 0) { segments }
        }
        .font(.caption2)
    }

    private var segments: some View {
        ForEach(Array(day.macros.enumerated()), id: \.offset) { _, figure in
            Text(figure.text)
                .foregroundStyle(figure.isOver ? Color.red : Color.secondary)
                .lineLimit(1)
        }
    }
}
