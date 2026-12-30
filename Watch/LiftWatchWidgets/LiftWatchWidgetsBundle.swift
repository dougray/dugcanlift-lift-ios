import SwiftUI
import WidgetKit

@main
struct LiftWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        LiftTodayWidget()
        LiftStepsWidget()
    }
}
