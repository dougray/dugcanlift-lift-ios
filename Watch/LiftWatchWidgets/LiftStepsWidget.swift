import LiftFace
import LiftSync
import SwiftUI
import WidgetKit

struct StepsEntry: TimelineEntry {
    var date: Date
    var steps: StepsState
    /// The step goal the phone sent, when one is set; the gauge is against it.
    var goal: Int?
}

/// One entry holding the current count, refreshed in half an hour (the watch app
/// also reloads it when it opens), and a midnight entry so a new day does not
/// keep yesterday's number.
struct StepsProvider: TimelineProvider {
    func placeholder(in context: Context) -> StepsEntry {
        StepsEntry(date: .now, steps: .count(6240), goal: 10_000)
    }

    /// A sample in the gallery and the face picker; today's real count anywhere else.
    func getSnapshot(in context: Context, completion: @escaping (StepsEntry) -> Void) {
        let isPreview = context.isPreview
        let sample = placeholder(in: context)
        Task {
            completion(await SnapshotSource.resolve(isPreview: isPreview, sample: sample, real: {
                let now = Date()
                let steps = await StepsToday.current(now: now)
                let goal = FaceInputStore().goals.flatMap { $0.steps > 0 ? Int($0.steps) : nil }
                return StepsEntry(date: now, steps: steps, goal: goal)
            }))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StepsEntry>) -> Void) {
        Task {
            let now = Date()
            let steps = await StepsToday.current(now: now)
            let inputs = FaceInputStore()
            let goal = inputs.goals.flatMap { $0.steps > 0 ? Int($0.steps) : nil }
            var entries = [StepsEntry(date: now, steps: steps, goal: goal)]
            if let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0),
                                                         matchingPolicy: .nextTime) {
                // After midnight a count is a new day's: nothing yet, so 0 once a read
                // has ever worked here and "allow" otherwise.
                let reset: StepsState = {
                    if case .count = steps { return inputs.stepsEverRead ? .count(0) : .needsPermission }
                    return steps
                }()
                entries.append(StepsEntry(date: midnight, steps: reset, goal: goal))
            }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
        }
    }
}

/// Today's steps on a face's corner or circular slot. No tap target of its own:
/// a tap opens the watch app's first screen.
struct LiftStepsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FaceKinds.steps, provider: StepsProvider()) { entry in
            LiftStepsView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("LIFT Steps")
        .description("Today's steps.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

struct LiftStepsView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StepsEntry

    var body: some View {
        switch family {
        case .accessoryCorner: corner
        default: circular
        }
    }

    private var spoken: String {
        switch entry.steps {
        case .count(let count): return FaceWords.steps(count.formatted())
        case .needsPermission: return FaceWords.stepsAllow
        case .unknown: return ""
        }
    }

    @ViewBuilder private var circular: some View {
        switch entry.steps {
        case .count(let count):
            if let goal = entry.goal {
                Gauge(value: Double(min(count, goal)), in: 0...Double(goal)) {
                    Image(systemName: "figure.walk")
                } currentValueLabel: {
                    Text(count.formatted(.number.notation(.compactName)))
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .accessibilityLabel(spoken)
            } else {
                VStack(spacing: 0) {
                    Image(systemName: "figure.walk")
                    Text(count.formatted(.number.notation(.compactName))).font(.headline).minimumScaleFactor(0.6)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
            }
        case .needsPermission:
            VStack(spacing: 0) {
                Image(systemName: "figure.walk")
                Text(FaceWords.allow).font(.caption2).minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
        case .unknown:
            Image(systemName: "figure.walk").accessibilityHidden(true)
        }
    }

    @ViewBuilder private var corner: some View {
        switch entry.steps {
        case .count(let count):
            Text(count.formatted())
                .widgetCurvesContent()
                .widgetLabel {
                    if let goal = entry.goal {
                        Gauge(value: Double(min(count, goal)), in: 0...Double(goal)) { EmptyView() }
                    } else {
                        Text(FaceWords.steps(count.formatted()))
                    }
                }
                .accessibilityLabel(spoken)
        case .needsPermission:
            Image(systemName: "figure.walk")
                .widgetLabel(FaceWords.allow)
                .accessibilityLabel(spoken)
        case .unknown:
            Image(systemName: "figure.walk").accessibilityHidden(true)
        }
    }
}

#Preview("Circular, goal", as: .accessoryCircular) {
    LiftStepsWidget()
} timeline: {
    StepsEntry(date: .now, steps: .count(6240), goal: 10_000)
}

#Preview("Circular, allow", as: .accessoryCircular) {
    LiftStepsWidget()
} timeline: {
    StepsEntry(date: .now, steps: .needsPermission, goal: nil)
}

#Preview("Corner", as: .accessoryCorner) {
    LiftStepsWidget()
} timeline: {
    StepsEntry(date: .now, steps: .count(6240), goal: 10_000)
}
