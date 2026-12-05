import HealthKit
import LiftKit
import SwiftUI

/// Live stats screen for a Run or Hike in progress. No map — per the design
/// spec, the watch's job is elapsed time / distance / pace ticking plus a
/// Finish/Discard control. Metrics and controls are separate vertical pages
/// (see `body`), and both controls confirm before acting.
struct OutdoorActivityView: View {
    @EnvironmentObject private var recorder: OutdoorActivityRecorder
    @EnvironmentObject private var library: OutdoorActivityLibrary
    @EnvironmentObject private var session: WorkoutSessionModel
    @State private var confirmingFinish = false
    @State private var confirmingDiscard = false
    /// Scale with the wearer's text size; `minimumScaleFactor` still keeps
    /// each number on one line.
    @ScaledMetric(relativeTo: .largeTitle) private var timeSize: CGFloat = 34
    @ScaledMetric(relativeTo: .title2) private var metricSize: CGFloat = 22

    /// The phone's own mi/km setting, which now travels in its application
    /// context (`DisplayUnitsContext`); miles until a phone has said.
    private var distanceUnit: DistanceUnit { session.distanceUnit }

    /// Two vertical pages, the way watchOS workout apps are laid out: the
    /// numbers a runner glances at, big, on the first; Finish and Discard a
    /// swipe away on the second, so neither is hit by accident mid-stride.
    var body: some View {
        TabView {
            metricsPage
            controlsPage
        }
        .tabViewStyle(.verticalPage)
        .navigationTitle(recorder.activity?.activityType.displayName ?? String(localized: "Activity"))
        // Finish ends the recording for good: a run can't be resumed once
        // it is finished, so it asks too.
        .confirmationDialog("Finish this \(activityNoun)?", isPresented: $confirmingFinish,
                            titleVisibility: .visible) {
            Button("Finish") { finish() }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text("It's saved to this watch and sent to Health.")
        }
        .confirmationDialog("Discard this \(activityNoun)?",
                            isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { recorder.discard() }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text("The route won't be saved.")
        }
    }

    private var activityNoun: String {
        recorder.activity?.activityType.displayName.lowercased() ?? String(localized: "activity")

    }

    private var metricsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if recorder.authorizationStatus == .denied || recorder.authorizationStatus == .restricted {
                    Label {
                        Text("Location access is off — grant it in Settings to record a route.")
                            .font(.caption2)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .foregroundStyle(DclTheme.accentText)
                }

                Text(Self.formatElapsed(recorder.elapsedSeconds))
                    .font(.system(size: timeSize, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .accessibilityLabel("Time")
                    .accessibilityValue(Self.formatElapsed(recorder.elapsedSeconds))

                metric(formatDistance(recorder.distanceMeters), label: String(localized: "Distance"))
                metric(formatPace(recorder.averagePaceSecondsPerKilometer), label: String(localized: "Pace"))
                if recorder.elevationGainMeters > 0 {
                    metric(formatElevation(recorder.elevationGainMeters), label: String(localized: "Elevation Gain"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }

    private func metric(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(.system(size: metricSize, weight: .medium, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundStyle(DclTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private var controlsPage: some View {
        List {
            Section {
                Button("Finish") { confirmingFinish = true }
                    .buttonStyle(.borderedProminent)
                    .tint(DclTheme.accent)
            }

            // Its own section, away from Finish, and it asks: a run can't be
            // run again.
            Section {
                Button("Discard", role: .destructive) { confirmingDiscard = true }
            }
        }
    }

    /// Finishing hands the recorder's own returned snapshot straight to
    /// `library.finish(_:)`, then resets the recorder to `nil` immediately so
    /// `RootView` returns to the start screen without waiting on the
    /// HealthKit export — the UI must not block on a write that can take a
    /// moment.
    ///
    /// The `HKWorkoutSession` is deliberately kept alive across that gap:
    /// `recorder.finish()` only tears down the location manager (GPS is no
    /// longer needed), not the session. The session — and the background
    /// runtime it grants — stays live until `library.finish(_:)`'s export
    /// attempt (success or failure) has actually completed, at which point
    /// `endFinishedSession(_:at:)` ends it. This closes the gap where dropping
    /// the wrist right after tapping Finish could suspend the app before an
    /// export in flight ever ran.
    private func finish() {
        guard let finished = recorder.finish() else { return }
        // This recording's session, captured now: by the time the export
        // settles a new run may have its own, which must be left alone.
        let finishingSession = recorder.finishingSession
        recorder.resetAfterFinish()
        Task {
            await library.finish(finished)
            recorder.endFinishedSession(finishingSession, at: finished.endedAt ?? Date())
        }
    }

    // MARK: - Formatting
    //
    // Inline, file-local formatting — matching the convention already used by
    // `ExerciseRow`/`LogSetView` in this app rather than introducing a new
    // LiftKit formatting type. `RestTimer.format(_:)` is mm:ss only and
    // built for a rest interval measured in minutes; a run or hike can run
    // past an hour, so this adds the hour component instead of reusing it.

    private static func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    private func formatDistance(_ meters: Double) -> String {
        String(format: "%.2f %@", distanceUnit.fromMeters(meters), distanceUnit.abbreviation)
    }

    /// `recorder.averagePaceSecondsPerKilometer` hands over the canonical
    /// per-kilometer number (see that property's doc comment); convert to
    /// seconds-per-`distanceUnit` here at the view layer by scaling by how
    /// many meters one unit of `distanceUnit` covers relative to a
    /// kilometer (1.0 for kilometers, ~1.609 for miles).
    private func formatPace(_ secondsPerKilometer: Double?) -> String {
        guard let secondsPerKilometer, secondsPerKilometer.isFinite else {
            return "--:-- /\(distanceUnit.abbreviation)"
        }
        let secondsPerUnit = secondsPerKilometer * (distanceUnit.toMeters(1) / 1000)
        let total = Int(secondsPerUnit.rounded())
        return String(format: "%d:%02d /%@", total / 60, total % 60, distanceUnit.abbreviation)
    }

    /// Feet beside miles, metres beside kilometres.
    private func formatElevation(_ meters: Double) -> String {
        distanceUnit == .miles
            ? String(format: "%.0f ft", meters * 3.28084)
            : String(format: "%.0f m", meters)
    }
}

// MARK: - Finished-activity storage + HealthKit export

/// Owns finished outdoor activities on this device and exports each one to
/// HealthKit once. Instantiated once at the app root and injected via
/// `@EnvironmentObject`, the same lifetime pattern `WorkoutSessionModel`
/// already uses — this needs to outlive any one recording so a finished
/// activity's `healthKitUUID` stamp (and the store itself) survives the
/// `OutdoorActivityView` disappearing once `OutdoorActivityRecorder.activity`
/// resets to `nil`.
@MainActor
final class OutdoorActivityLibrary: ObservableObject {
    @Published private(set) var store = OutdoorActivityStore()

    /// Set when the most recent HealthKit export attempt failed; cleared to
    /// `nil` on a successful export. Surfaced to the user in
    /// `OutdoorActivityView` (see I3 in the final-review fix wave) so a
    /// failed, non-retried export is never silently swallowed.
    @Published private(set) var lastExportError: Error?

    /// The activity whose export failed, so the start screen can offer to
    /// try again. The recording screen is gone by the time an export
    /// settles, so a failure shown only there was never seen.
    @Published private(set) var failedExport: OutdoorActivity?

    private let exporter = HealthKitExporter(healthStore: HKHealthStore())

    /// The app's one `WorkoutSessionModel`, injected from `LiftWatchApp`.
    /// `OutdoorActivityLibrary` has no `SyncOutbox`/`PhoneSyncTransport` of
    /// its own on purpose — see `WorkoutSessionModel.
    /// enqueueOutdoorActivityFinished(id:revision:updatedAt:)` for why a
    /// second `PhoneSyncTransport` would conflict with this one over
    /// `WCSession`'s single delegate slot. Reusing `session`'s outbox is the
    /// cheaper, conflict-free way to notify the phone.
    private let session: WorkoutSessionModel

    init(session: WorkoutSessionModel) {
        self.session = session
    }

    /// Records a just-finished activity immediately, then awaits its
    /// HealthKit export. `async` rather than fire-and-forget: the caller
    /// (`OutdoorActivityView.finish()`) needs to know when the export
    /// attempt has settled so it can end the `HKWorkoutSession` only then —
    /// not before, or a dropped wrist right after tapping Finish could
    /// suspend the app mid-export with no way to retry. The UI itself still
    /// doesn't block on this: the caller resets the recorder back to the
    /// start screen first, then awaits this in its own `Task`.
    func finish(_ activity: OutdoorActivity) async {
        store.store(activity)
        session.enqueueOutdoorActivityFinished(
            id: activity.id,
            revision: activity.revision,
            updatedAt: activity.updatedAt
        )
        await exportAndMark(activity)
    }

    /// Exports `activity`, then stamps and re-stores the returned UUID via
    /// `OutdoorActivity.markExported(_:)` — the exact "mutate a local copy,
    /// re-assign it" contract that value type requires, matching
    /// `OutdoorActivityRecorder.finish()`'s own `current.finish(at:)` /
    /// `activity = current` shape. Stamping here (after export actually
    /// succeeds) is what lets `HealthKitExporter`'s own
    /// `guard activity.healthKitUUID == nil` protect a future retry from
    /// ever writing the same workout into Health twice.
    private func exportAndMark(_ activity: OutdoorActivity) async {
        // A Start-then-immediately-Finish produces an activity with no
        // route points and no distance — skip exporting an empty HKWorkout
        // to Health for it. (lift-ios has this same gap today; this fix is
        // watch-only.)
        guard !activity.routePoints.isEmpty || activity.distanceMeters > 0 else { return }
        do {
            guard let uuid = try await exporter.exportOutdoorActivity(activity) else { return }
            var updated = activity
            guard updated.markExported(uuid) else { return }
            store.store(updated)
            // Enqueue again at the post-export revision: `finish(_:)` already
            // enqueued once at the pre-export revision (deliberately not
            // delayed until now — an export failure must still tell the
            // phone the activity finished), and SyncOutbox.enqueue collapses
            // entries by workout ID keeping the higher revision, so this
            // replaces rather than duplicates that entry.
            session.enqueueOutdoorActivityFinished(
                id: updated.id,
                revision: updated.revision,
                updatedAt: updated.updatedAt
            )
            lastExportError = nil
            if failedExport?.id == activity.id { failedExport = nil }
        } catch {
            // Non-fatal: the activity is already recorded locally in
            // `store`, and `healthKitUUID` stays `nil`. There is currently
            // no automatic retry path — the failure is recorded in
            // `lastExportError` (surfaced to the user in
            // `OutdoorActivityView`) so it isn't silently swallowed.
            lastExportError = error
            failedExport = activity
        }
    }

    /// Tries the failed export again, from the start screen. The exporter
    /// refuses an activity that already carries a Health UUID, so a retry
    /// can never write the same workout twice.
    func retryFailedExport() async {
        guard let activity = failedExport else { return }
        await exportAndMark(activity)
    }

    /// "Not now": the activity stays recorded on the watch and in the phone's
    /// outbox; only the prompt goes.
    func dismissFailedExport() {
        failedExport = nil
        lastExportError = nil
    }
}
