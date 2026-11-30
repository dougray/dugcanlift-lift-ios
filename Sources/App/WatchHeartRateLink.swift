import Foundation
import HealthKit
import WatchConnectivity
import LiftSync

// Path B, the phone's side: heart rate from LIFT on the Apple Watch, live,
// during a run the phone records.
//
// The phone asks the watch to start (`HKHealthStore.startWatchApp(with:completion:)`);
// the watch runs a workout session that measures heart rate, mirrors it here,
// and sends each reading as a `RunHeartRatePayload`. The phone keeps the run
// and exports it; the watch saves nothing. Tracked and shown, never targeted.
//
// The decisions are values below, tested without a watch; `WatchHeartRateLink`
// is the HealthKit wiring around them.

/// Whether LIFT's watch app can measure a run: a watch is paired and LIFT is
/// installed on it, read from the app's one `WCSession`.
@MainActor
protocol WatchAvailability {
    var isWatchAppReady: Bool { get }
}

enum WatchAvailabilityRule {
    /// Ready only with a session that is up, a paired watch, LIFT installed on
    /// it, and Health on this phone. `isPaired` and `isWatchAppInstalled` mean
    /// nothing before the session activates, so not activated is not ready.
    static func ready(supported: Bool, activated: Bool, paired: Bool, installed: Bool, healthAvailable: Bool) -> Bool {
        supported && activated && paired && installed && healthAvailable
    }
}

/// The real one. It reads `WCSession.default` and never activates it or takes
/// its delegate: `WatchSyncReceiver` owns the app's one session (activated
/// from `LiftApp.init`), and WatchConnectivity allows a single delegate.
struct PairedWatchAvailability: WatchAvailability {
    var isWatchAppReady: Bool {
        let supported = WCSession.isSupported()
        let session = supported ? WCSession.default : nil
        return WatchAvailabilityRule.ready(
            supported: supported,
            activated: session?.activationState == .activated,
            paired: session?.isPaired ?? false,
            installed: session?.isWatchAppInstalled ?? false,
            healthAvailable: HKHealthStore.isHealthDataAvailable())
    }
}

/// Where Settings shows the Apple Watch row.
enum HeartRateWatchRow {
    /// When the watch can measure a run, and also while it is the chosen
    /// setting, so a person whose watch is away still sees what they chose.
    static func shows(ready: Bool, setting: HeartRateSetting) -> Bool {
        ready || setting == .watch
    }
}

/// The watch, as `ActiveRun` uses it. `WatchHeartRateLink` is the real one.
///
/// Every call names its run, so a late answer from a run that is over can
/// never start or stop the watch for the run after it.
@MainActor
protocol WatchHeartRateLinking: AnyObject {
    /// Asks the watch to start measuring for `run`, a run, walk or hike
    /// (`activity`, which the watch's workout takes). Throws when it cannot be
    /// asked or did not launch; a watch that starts but never sends is not an
    /// error, only a run with no live number.
    func start(run: UUID, activity: OutdoorActivityType) async throws
    /// Ends the watch's session for `run`. A no-op for any run but the one the
    /// watch is measuring; safe at any time, and more than once.
    func stop(run: UUID)
    /// Asks the watch to start again for `run`, after its session was lost.
    /// Does nothing unless `run` is still the one the watch is measuring for,
    /// so a late re-ask from a run that is over never starts the watch for the
    /// next. A failure leaves `run` wanting the watch: the next try may reach it.
    func reask(run: UUID) async throws
    /// Each reading, on the main actor.
    var onReading: (@MainActor (Int, Date) -> Void)? { get set }
    /// The session the run listens to ended, failed or lost the watch, on the
    /// main actor. The run decides whether to ask again (`WatchReask`).
    var onDropped: (@MainActor () -> Void)? { get set }
}

/// Which run the watch is measuring for, if any.
struct WatchLinkRuns: Equatable {
    private(set) var current: UUID?

    var wantsWatch: Bool { current != nil }

    mutating func began(_ run: UUID) {
        current = run
    }

    /// Whether `run` is still the one being measured, so a re-ask for it acts.
    func isCurrent(_ run: UUID) -> Bool {
        current == run
    }

    /// True when `run` was the one being measured, so the stop acts. A stale
    /// stop from a run that is over changes nothing.
    mutating func stop(_ run: UUID) -> Bool {
        guard current == run else { return false }
        current = nil
        return true
    }
}

/// What a run does with the watch once it has asked it to start.
enum WatchLinkStart {
    struct DidNotLaunch: Error {}

    /// The watch is the run's source only when it could be asked. A failure is
    /// no live source at all -- never a strap or Health swapped in -- and Health
    /// fills the summary after the run, as for any run no source spoke for.
    static func source(started: Bool) -> LiveHeartRateSource? {
        started ? .watch : nil
    }

    /// `startWatchApp`'s answer: started only on success with no error. A
    /// `false` with no error is still a watch that did not launch, so the run
    /// does not show "from Apple Watch" for a watch that never heard it.
    static func failure(success: Bool, error: Error?) -> Error? {
        if let error { return error }
        return success ? nil : DidNotLaunch()
    }
}

/// When the phone asks a dropped watch again.
///
/// The watch tries to reach the phone for about 17 seconds (2, 5 and 10 s,
/// `RunHeartRateRelayPolicy.reconnectDelays`) and then ends its relay, so a
/// run longer than a dropout would otherwise lose its watch for good. The
/// phone asks it to start again instead: 10 s after the drop, then 30 s, then
/// every 60 s for as long as the run wants the watch. Only the watch is ever
/// asked -- never a strap or Health in its place -- and a reading reaching the
/// phone is the watch back, which starts the waits over. A re-ask that reaches
/// a watch still relaying starts nothing there
/// (`RunHeartRateRelayPolicy.shouldStart`).
struct WatchReask: Equatable {
    /// The waits before each re-ask, in order; the last repeats.
    static let delays: [TimeInterval] = [10, 30, 60]

    /// Re-asks made since the watch was last heard.
    private(set) var asked = 0

    /// The wait before the next re-ask.
    var nextDelay: TimeInterval {
        Self.delays[min(asked, Self.delays.count - 1)]
    }

    mutating func didAsk() {
        asked += 1
    }

    /// A reading arrived: the watch is back, and the next drop starts over.
    mutating func watchIsBack() {
        asked = 0
    }

    enum Step: Equatable {
        /// Ask the watch to start again.
        case ask
        /// Not now (Finish is deciding), but the run may go on: wait again.
        case wait
        /// The run is over, is another run, or does not listen to the watch.
        case stop
    }

    /// What a re-ask does when its wait is up. `sameRun` is the run that asked
    /// the watch first, by its token, still recording.
    static func step(sameRun: Bool, sourceIsWatch: Bool, finishing: Bool) -> Step {
        guard sameRun, sourceIsWatch else { return .stop }
        return finishing ? .wait : .ask
    }
}

/// What the link does with a mirrored session HealthKit hands it.
enum WatchMirrorDecision: Equatable {
    /// A run asked for it: listen to it (again, after the watch reconnected).
    case adopt
    /// Nobody asked, or the run is over: end it, which ends the watch's
    /// session and discards its workout, so nothing is left running there.
    case end

    static func decide(runWantsWatch: Bool) -> WatchMirrorDecision {
        runWantsWatch ? .adopt : .end
    }
}

@MainActor
final class WatchHeartRateLink: NSObject, WatchHeartRateLinking {
    static let shared = WatchHeartRateLink()

    /// How long a closing session waits for its `stop` to be sent before it is
    /// ended anyway.
    static let closeGrace: Duration = .seconds(2)

    var onReading: (@MainActor (Int, Date) -> Void)?
    var onDropped: (@MainActor () -> Void)?

    private let healthStore = HKHealthStore()
    /// The session the watch mirrored here, while a run listens to it.
    private var mirrored: HKWorkoutSession?
    private var runs = WatchLinkRuns()
    private var installed = false
    /// What the current run is, so a re-ask starts the same kind of workout.
    private var activity: OutdoorActivityType = .run

    /// Installs the mirroring handler. Called once, from `LiftApp.init`:
    /// HealthKit says to set it promptly at launch, because a watch that
    /// mirrors to a phone app that is not running launches it in the
    /// background, and the handler is how that session is heard -- and ended,
    /// when no run wants it, so a watch is never left measuring for nobody.
    func install() {
        guard !installed, HKHealthStore.isHealthDataAvailable() else { return }
        installed = true
        // HealthKit calls this on a background queue.
        healthStore.workoutSessionMirroringStartHandler = { [weak self] session in
            Task { @MainActor in self?.received(session) }
        }
    }

    func start(run: UUID, activity: OutdoorActivityType) async throws {
        install()
        runs.began(run)
        self.activity = activity
        do {
            try await launchWatchApp()
        } catch {
            _ = runs.stop(run)
            throw error
        }
    }

    func reask(run: UUID) async throws {
        guard runs.isCurrent(run) else { return }
        // The watch starts a new relay and mirrors it here, where `received`
        // adopts it. A failure keeps the run: the next re-ask may reach it.
        try await launchWatchApp()
    }

    /// `startWatchApp` for the current run, walk or hike: a walk was started
    /// on the watch as a running workout before. The completion form, so a `false`
    /// with no error is a failure decided here (`WatchLinkStart.failure`), not
    /// left to the bridge.
    private func launchWatchApp() async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity.workoutActivityType
        configuration.locationType = .outdoor
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            healthStore.startWatchApp(with: configuration) { success, error in
                if let failure = WatchLinkStart.failure(success: success, error: error) {
                    continuation.resume(throwing: failure)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func stop(run: UUID) {
        guard runs.stop(run) else { return }
        onReading = nil
        onDropped = nil
        guard let mirrored else { return }
        self.mirrored = nil
        close(mirrored)
    }

    /// Ends a mirrored session three ways, so the watch ends its relay and
    /// discards its workout even if one of them never reaches it: a `stop`
    /// command, `stopActivity`, then `end()`. The phone's workout is the one
    /// that goes to Health.
    private func close(_ session: HKWorkoutSession) {
        session.delegate = nil
        let closing = Closing(session)
        if let data = try? RunHeartRateCommand.stop.encoded() {
            session.sendToRemoteWorkoutSession(data: data) { _, _ in
                Task { @MainActor in closing.end() }
            }
        }
        session.stopActivity(with: .now)
        Task { @MainActor in
            try? await Task.sleep(for: Self.closeGrace)
            closing.end()
        }
    }

    private func received(_ session: HKWorkoutSession) {
        switch WatchMirrorDecision.decide(runWantsWatch: runs.wantsWatch) {
        case .adopt:
            if let mirrored, mirrored !== session { mirrored.delegate = nil }
            session.delegate = self
            mirrored = session
        case .end:
            close(session)
        }
    }

    private func deliver(_ readings: [RunHeartRatePayload], from session: HKWorkoutSession) {
        guard session === mirrored, let onReading else { return }
        for reading in readings { onReading(reading.bpm, reading.at) }
    }

    private func lost(_ session: HKWorkoutSession) {
        // The watch ended or failed (its own run or lift took the session, or
        // it gave up on a phone it could not reach). The run keeps the watch as
        // its source and shows no number; nothing else is swapped in. The run
        // asks the watch again (`WatchReask`).
        guard session === mirrored else { return }
        mirrored = nil
        onDropped?()
    }

    private func disconnected(_ session: HKWorkoutSession) {
        // The watch tries to reconnect on its own and may give up while the
        // phone is out of reach, when its end never arrives here. The run
        // starts its re-asks now too; one that reaches a watch still relaying
        // starts nothing there.
        guard session === mirrored else { return }
        onDropped?()
    }
}

/// Ends a session once, whichever of the `stop` send or the grace period comes
/// first.
@MainActor
private final class Closing {
    private let session: HKWorkoutSession
    private var done = false

    init(_ session: HKWorkoutSession) { self.session = session }

    func end() {
        guard !done else { return }
        done = true
        session.end()
    }
}

extension WatchHeartRateLink: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        // Decoded here, off the main actor; anything that is not a reading
        // (garbage, a zero) is dropped, never a crash.
        let readings = RunHeartRatePayload.decodeAll(data)
        guard !readings.isEmpty else { return }
        Task { @MainActor [weak self] in self?.deliver(readings, from: workoutSession) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended || toState == .stopped else { return }
        Task { @MainActor [weak self] in self?.lost(workoutSession) }
    }

    /// A failed session is a lost one, as an ended one is.
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor [weak self] in self?.lost(workoutSession) }
    }

    /// The watch tries the phone again after 2, 5 and 10 seconds
    /// (`RunHeartRateRelayPolicy`), and a reconnect arrives as a mirrored
    /// session, adopted above. The run re-asks it as well, in case it gave up.
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor [weak self] in self?.disconnected(workoutSession) }
    }
}
