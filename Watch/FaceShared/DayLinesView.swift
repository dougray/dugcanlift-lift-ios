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
    /// A rectangular complication holds three lines and clips a fourth, so it
    /// shows the stale label or, when the totals are fresh, the steps: never both.
    var compact = false
    /// The watch app draws the steps line itself (a button, when access is needed).
    var showsSteps = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(day.kcal.text)
                .font(.headline)
                .foregroundStyle(day.kcal.isOver ? Color.red : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            macros
            if let stale = day.staleLabel {
                Text(stale).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if showsSteps, let steps = day.steps, !(compact && day.staleLabel != nil) {
                Text(steps).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.accessibilityText)
    }

    /// One line, scaled down as a whole to fit and never wrapped: wrapped it is
    /// three lines tall, which a rectangular complication clips. It is the text
    /// `DayFace.lines` joins, two spaces between figures, with an over-goal figure
    /// red. The widest it gets ("P 142/160  C 142/167  F 49/49") fits at about 0.8.
    private var macros: some View {
        Text(macroLine)
            .font(.caption2)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var macroLine: AttributedString {
        var line = AttributedString()
        for (index, figure) in day.macros.enumerated() {
            if index > 0 { line += AttributedString("  ") }
            var part = AttributedString(figure.text)
            part.foregroundColor = figure.isOver ? Color.red : Color.secondary
            line += part
        }
        return line
    }
}
