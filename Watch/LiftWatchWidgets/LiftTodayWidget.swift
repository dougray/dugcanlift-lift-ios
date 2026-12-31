import LiftFace
import SwiftUI
import WidgetKit

/// The LIFT Face as a complication: the day by default, the workout over it
/// while a lift runs. The lines are the same views the watch app's own face
/// draws (`Watch/FaceShared`).
struct LiftTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FaceKinds.today, provider: FaceProvider()) { entry in
            LiftTodayView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("LIFT Today")
        .description("Today's calories and macros, and your workout while you lift.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct LiftTodayView: View {
    let entry: FaceEntry

    var body: some View {
        Group {
            if entry.state.mode == .workout, let workout = entry.state.workout {
                WorkoutLinesView(workout: workout, now: entry.date, compact: true)
            } else {
                DayLinesView(day: entry.state.day, compact: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The tap: the food log on a day, the workout during one.
        .widgetURL(entry.state.link.url)
    }
}

#Preview("Day", as: .accessoryRectangular) {
    LiftTodayWidget()
} timeline: {
    FaceEntry(date: FaceSamples.sampleNow, state: FaceSamples.day)
}

#Preview("Stale", as: .accessoryRectangular) {
    LiftTodayWidget()
} timeline: {
    FaceEntry(date: FaceSamples.sampleNow, state: FaceSamples.stale)
}

#Preview("Goal not set", as: .accessoryRectangular) {
    LiftTodayWidget()
} timeline: {
    FaceEntry(date: FaceSamples.sampleNow, state: FaceSamples.goalNotSet)
}

#Preview("Workout", as: .accessoryRectangular) {
    LiftTodayWidget()
} timeline: {
    FaceEntry(date: FaceSamples.sampleNow, state: FaceSamples.workout)
}
