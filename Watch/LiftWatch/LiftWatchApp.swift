import HealthKit
import LiftFace
import LiftKit
import SwiftUI
import WatchKit
import WidgetKit

/// Receives the workout configuration the phone sends with
/// `HKHealthStore.startWatchApp(with:completion:)` when it starts a run whose heart
/// rate comes from this watch (path B), and hands it to the relay.
final class LiftWatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        RunHeartRateRelay.start(workoutConfiguration)
    }
}

@main
struct LiftWatchApp: App {
    @WKApplicationDelegateAdaptor(LiftWatchAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session: WorkoutSessionModel
    // Instantiated once here, exactly like `session` above: `start(type:)`/
    // `finish()`/`discard()` are all designed to be called repeatedly on one
    // long-lived instance (each `start` guards on `activity == nil`), not
    // re-created per recording.
    @StateObject private var outdoorRecorder: OutdoorActivityRecorder
    @StateObject private var outdoorLibrary: OutdoorActivityLibrary
    // The lifting session's HealthKit half. Built here for the same reason
    // `outdoorRecorder` is: one long-lived instance, started and finished
    // repeatedly, and the same object the model ends and the Now screen
    // reads a heart rate from.
    @StateObject private var heartRate: LiftingSessionRecorder

    // A custom `init` (rather than each property's own default expression)
    // is what lets `outdoorLibrary` be handed the same `session` instance
    // this scene injects everywhere else, so its finished-activity
    // notification rides `session`'s existing `SyncOutbox`/
    // `PhoneSyncTransport` instead of standing up a second `WCSession`
    // delegate (see `WorkoutSessionModel.enqueueOutdoorActivityFinished`).
    init() {
        let heartRate = LiftingSessionRecorder()
        // The face's inputs live in the watch's own App Group. A snapshot a
        // killed process left behind is cleared before anything reads it.
        let faceFeed = FaceFeed()
        // A complication cannot read the world; it reads what this app wrote. So
        // every real change reloads it, once.
        faceFeed.onChange = { Self.reloadComplications() }
        faceFeed.launch()
        let session = WorkoutSessionModel(heartRate: heartRate, faceFeed: faceFeed)
        _heartRate = StateObject(wrappedValue: heartRate)
        _session = StateObject(wrappedValue: session)
        let outdoorRecorder = OutdoorActivityRecorder()
        _outdoorRecorder = StateObject(wrappedValue: outdoorRecorder)
        // The phone's run never takes the one workout session from the
        // watch's own run or lift (RunHeartRateRelay).
        RunHeartRateRelay.isWatchBusy = {
            outdoorRecorder.activity != nil || outdoorRecorder.finishingSession != nil || heartRate.isRunning
        }
        _outdoorLibrary = StateObject(wrappedValue: OutdoorActivityLibrary(session: session))
    }

    /// Both kinds: the day's complication and the steps one, which moves without
    /// the app (so the scene becoming active reloads them as well).
    private static func reloadComplications() {
        WidgetCenter.shared.reloadTimelines(ofKind: FaceKinds.today)
        WidgetCenter.shared.reloadTimelines(ofKind: FaceKinds.steps)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .environmentObject(outdoorRecorder)
                .environmentObject(outdoorLibrary)
                .environmentObject(heartRate)
                .environmentObject(session.shoppingList)
                .environmentObject(session.faceFeed)
                // Applied once at the root rather than per screen: every view
                // below inherits the palette, so a new screen is themed by
                // default instead of by remembering to be.
                .liftWatchTheme()
                // Becoming active is the moment the plan matters and the
                // moment it is most likely to be stale — the phone may have
                // accepted a coach's plan while this app was asleep.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        session.requestPlan()
                        Self.reloadComplications()
                    }
                }
        }
    }
}
