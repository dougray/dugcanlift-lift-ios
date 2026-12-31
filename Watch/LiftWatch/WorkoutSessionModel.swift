import Foundation
import LiftKit
import SwiftUI
import LiftSync
import WatchKit

/// Owns the workout the watch is training against right now.
///
/// The watch is authoritative for its own edits: it writes locally first and
/// only then tries the phone. Nothing here blocks on connectivity, because the
/// phone is regularly out of range mid-set.
@MainActor
final class WorkoutSessionModel: ObservableObject {

    @Published private(set) var draft: WorkoutDraft? {
        didSet { scheduleFacePublish() }
    }
    @Published private(set) var store = WorkoutStore()
    @Published private(set) var outbox = SyncOutbox()
    /// Retained regardless of whether a phone exists. See
    /// `StandaloneFoodLog`'s doc comment for why `SyncOutbox` cannot serve
    /// this purpose.
    let foodLog = StandaloneFoodLog()
    /// Finished sessions the phone has not acknowledged, on disk, for the
    /// same reason the food log is: `SyncOutbox` dies with the app and the
    /// OS queue behind `transferUserInfo` cannot be read back. See
    /// `UnsentSessionLog`.
    let unsentSessions = UnsentSessionLog()
    /// Every start, stop and skip goes through here (the Rest page and
    /// `logSet` both assign it), so this is where the end-of-rest alert is
    /// scheduled -- not in `RestTimerView`, whose timer only runs while that
    /// page is on screen. After Log Set the lifter is on the exercise list.
    @Published var restTimer = RestTimer() {
        didSet {
            scheduleRestAlert()
            scheduleFacePublish()
        }
    }
    /// The phone's kg/lb setting, as its application context last carried it
    /// (`DisplayUnitsContext`), and kept across launches. Pounds until a phone
    /// says otherwise, which is what this always was.
    @Published var unit: WeightUnit = WorkoutSessionModel.storedUnit(DisplayUnitsContext.weightUnitKey, .pounds) {
        didSet {
            UserDefaults.standard.set(unit.rawValue, forKey: DisplayUnitsContext.weightUnitKey)
            // The face prints the prescription in this unit.
            scheduleFacePublish()
        }
    }
    /// The phone's mi/km setting, for outdoor distance, pace and elevation.
    @Published var distanceUnit: DistanceUnit = WorkoutSessionModel.storedUnit(DisplayUnitsContext.distanceUnitKey, .miles) {
        didSet { UserDefaults.standard.set(distanceUnit.rawValue, forKey: DisplayUnitsContext.distanceUnitKey) }
    }
    @Published var servingUnit: ServingUnit = .grams
    @Published private(set) var isPhoneReachable = false
    @Published private(set) var recentFoodsSnapshot: RecentFoodsSnapshot?

    /// Effort reads as RIR (reps in reserve, 10 - RPE): the phone's "Show
    /// effort as RIR", as the newest plan it pushed carried it (`effort`).
    /// Kept on the watch so a free-entry set reads the same way; only the
    /// words change, and every set logged still carries RPE.
    @Published private(set) var showsRIR: Bool = UserDefaults.standard.bool(forKey: WorkoutSessionModel.effortKey) {
        didSet {
            UserDefaults.standard.set(showsRIR, forKey: WorkoutSessionModel.effortKey)
            // A freestyle set's effort reads RPE or RIR on the face.
            scheduleFacePublish()
        }
    }
    static let effortKey = "showsEffortAsRIR"

    /// Today's plan, as the phone last pushed it. `nil` is not a failure —
    /// it is the free-entry flow this app has always had, unchanged.
    @Published private(set) var plan: WorkoutPlan?

    /// `plan`, when it is today's. The phone sends nothing on a day with no
    /// plan, so a plan received yesterday is still held here and must not be
    /// offered as today's workout.
    var todaysPlan: WorkoutPlan? {
        guard let plan, plan.isScheduled(for: .now) else { return nil }
        return plan
    }
    /// Where the lifter is inside that plan. Non-nil only while a planned
    /// workout is actually being trained.
    @Published private(set) var guided: GuidedSession? {
        didSet { scheduleFacePublish() }
    }
    /// What the Now screen says when the set just logged starts no rest:
    /// "Next: Seated Cable Rows" inside a superset round, "Drop set next"
    /// before a drop set (`GuidedSession.Rest`). `nil` whenever a rest did
    /// start, and before any set.
    @Published private(set) var restCue: String?

    /// The plan's identity and revision, straight off the envelope — the
    /// same reconciliation rule `WorkoutStore` applies to a workout: a newer
    /// revision replaces, an older one is ignored.
    private var planID: UUID?
    private var planRevision = 0
    /// Keeps the triggers that ask for a plan together — the app becoming
    /// active, the phone becoming reachable — from asking twice.
    private var planRequests = PlanRequestGate()

    /// What rest to start when the set just logged prescribed none. Matches
    /// `RestTimer`'s own default, so an unplanned session rests exactly as it
    /// did before any of this existed.
    static let defaultRestSeconds = 90

    private let transport: PhoneSyncTransport
    /// The LIFT Face's ledger and inputs, in the watch's own App Group.
    let faceFeed: FaceFeed
    private var facePublishPending = false
    private let foodSnapshotStore: RecentFoodsSnapshotStore
    /// The phone's shopping list, newest push kept on disk. Shown by
    /// `ShoppingListView`; ticks go back through this model's transport.
    let shoppingList: ShoppingListStore
    /// Heart rate and wrist-down runtime for a lifting session. Optional so
    /// a test (or a preview) can build a model with no HealthKit at all.
    private let heartRate: LiftingSessionRecorder?

    init(transport: PhoneSyncTransport = PhoneSyncTransport(),
         foodSnapshotStore: RecentFoodsSnapshotStore = RecentFoodsSnapshotStore(),
         shoppingList: ShoppingListStore = ShoppingListStore(fileURL: ShoppingListStore.defaultURL),
         heartRate: LiftingSessionRecorder? = nil,
         faceFeed: FaceFeed = FaceFeed()) {
        self.faceFeed = faceFeed
        self.transport = transport
        self.foodSnapshotStore = foodSnapshotStore
        self.shoppingList = shoppingList
        self.heartRate = heartRate
        recentFoodsSnapshot = foodSnapshotStore.cached
        transport.onEnvelope = { [weak self] envelope in
            Task { @MainActor in self?.receive(envelope) }
        }
        transport.onReachabilityChange = { [weak self] reachable in
            Task { @MainActor in
                self?.isPhoneReachable = reachable
                if reachable {
                    self?.flushOutbox()
                    // The phone pushes on its own activation too, but this
                    // covers the watch waking first: asking costs one queued
                    // envelope and answers the question the Now screen needs
                    // answered before the lifter starts.
                    self?.requestPlan()
                }
            }
        }
        transport.onTransferFailed = { [weak self] envelope in
            Task { @MainActor in self?.outbox.handoverFailed(envelope) }
        }
        transport.onApplicationContext = { [weak self] context in
            Task { @MainActor in self?.receiveApplicationContext(context) }
        }
        transport.activate()
        // Whatever the phone has not acknowledged goes back in the queue on
        // every launch. A session finished while the phone was in a locker,
        // or while LIFT was not installed on it at all, is offered again
        // here and keeps being offered until the phone says it has it.
        for envelope in unsentSessions.pending { outbox.enqueue(envelope) }
        flushOutbox()
        if let latest = transport.latestApplicationContext() {
            receiveApplicationContext(latest)
        }
        #if DEBUG
        ingestEnvelopeFromLaunchEnvironment()
        ingestDayFeedFromLaunchEnvironment()
        #endif
        heartRate?.onSamples = { [weak self] in self?.updateSetHeartRates() }
    }

    #if DEBUG
    /// Accepts one `SyncEnvelope`, as JSON, from the launch environment:
    ///
    ///     SIMCTL_CHILD_LIFT_SYNC_ENVELOPE="$(cat plan.json)" \
    ///       xcrun simctl launch "<watch simulator>" com.dugcanlift.lift.watchkitapp
    ///
    /// DEBUG only. It was written when this app was a separate `WKWatchOnly`
    /// app that LIFT for iPhone could not reach at all; now it is that app's
    /// companion and a reachable phone delivers a plan by `sendMessage`. It
    /// stays for what the simulator still cannot do: `transferUserInfo` is
    /// never delivered between a paired iPhone and Apple Watch simulator
    /// (Apple DTS; the payload reaches the peer's `wcd` and is dropped), so a
    /// plan the phone queued while this app was not running never arrives
    /// there, and an envelope a test needs — an older revision, a plan with
    /// blank sets, one the phone would not build — can be put in front of
    /// the app without a phone at all.
    ///
    /// A plan's `scheduledFor` must be today, or absent, or `receivePlan`
    /// sets it aside as yesterday's.
    ///
    /// It deliberately goes through `receive(_:)`, the same method the
    /// transport calls, rather than assigning `plan` directly: the decode,
    /// the revision rule and the guided start are then the real ones, and
    /// only the delivery is by hand.
    private func ingestEnvelopeFromLaunchEnvironment() {
        guard let json = ProcessInfo.processInfo.environment["LIFT_SYNC_ENVELOPE"],
              let data = json.data(using: .utf8),
              let envelope = try? SyncEnvelope.decoder.decode(SyncEnvelope.self, from: data)
        else { return }
        receive(envelope)
    }

    /// DEBUG only: `LIFT_DAY_FEED` is a JSON dictionary fed to the day feed as an
    /// application context would be, so a simulator with no phone can show a day.
    private func ingestDayFeedFromLaunchEnvironment() {
        guard let json = ProcessInfo.processInfo.environment["LIFT_DAY_FEED"],
              let data = json.data(using: .utf8),
              let context = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        faceFeed.receive(context: context)
    }
    #endif

    // MARK: - Training

    func startWorkout(named name: String, focus: TrainingFocus = .bodybuilding) {
        let workout = WorkoutDraft(name: name, focus: focus)
        draft = workout
        store.store(workout)
        heartRate?.start()
    }

    /// Starts today's plan: one draft exercise per planned exercise, in the
    /// plan's own order, and a `GuidedSession` tracking position through it.
    ///
    /// What gets logged is an ordinary `WorkoutDraft` — the plan decides what
    /// to put in front of the lifter, never what a set *is* — so revisions,
    /// the outbox and `SESSION_FINISHED` behave exactly as they do for a
    /// workout typed in from nothing.
    func startPlannedWorkout() {
        guard let plan = todaysPlan, !plan.exercises.isEmpty else { return }
        let exercises = plan.exercises.enumerated().map { index, exercise in
            DraftExercise(
                // The plan carries no exercise ids (PLAN-FORMAT gives
                // workouts none), so position is the reference — and it is
                // stable, because the draft is built from the plan once and
                // the plan is never swapped underneath a running session.
                exerciseRefID: "plan:\(index)",
                name: exercise.name,
                orderIndex: index,
                equipment: exercise.equipment,
                sets: []
            )
        }
        let workout = WorkoutDraft(name: plan.name, exercises: exercises)
        draft = workout
        store.store(workout)
        guided = GuidedSession(plan: plan)
        restCue = nil
        heartRate?.start()
    }

    /// The draft exercise the guided session is currently on, or `nil` when
    /// nothing is being guided.
    var guidedExerciseID: UUID? {
        guard let guided, let draft, let index = guided.currentExerciseIndex,
              draft.exercises.indices.contains(index) else { return nil }
        return draft.exercises[index].id
    }

    /// The prescription for the set about to be logged against `exerciseID`,
    /// or `nil` when that exercise is not the guided one.
    func prescription(for exerciseID: UUID) -> PrescribedSet? {
        guard guidedExerciseID == exerciseID else { return nil }
        return guided?.currentPrescription
    }

    func lastPerformed(for exerciseID: UUID) -> LastPerformed? {
        guard guidedExerciseID == exerciseID else { return nil }
        return guided?.currentExercise?.lastPerformed
    }

    /// The side the next set against `exerciseID` should be logged on, or
    /// `nil` when this exercise says nothing about sides — which is every
    /// exercise of a plan without them, and everything logged off plan.
    ///
    /// A suggestion, not a decision: `LogSetView` starts its control here and
    /// the lifter can move it, exactly as the phone's Add set does.
    func suggestedSide(for exerciseID: UUID) -> PlanSide? {
        guard guidedExerciseID == exerciseID else { return nil }
        return guided?.currentSide
    }

    /// "Superset A · A1" for a draft exercise built from a grouped plan
    /// exercise, or `nil` -- for an ungrouped one, one added off plan, and
    /// everything when no plan is being trained.
    func groupLabel(for exerciseID: UUID) -> PlanGroupLabel? {
        guard let guided, let draft,
              let index = draft.exercises.firstIndex(where: { $0.id == exerciseID }),
              draft.exercises[index].exerciseRefID == "plan:\(index)"
        else { return nil }
        let labels = guided.plan.groupLabels
        return labels.indices.contains(index) ? labels[index] : nil
    }

    /// Whether the next set against `exerciseID` is a drop or rest-pause set,
    /// or `nil` for a straight one and for anything not the guided exercise.
    func suggestedKind(for exerciseID: UUID) -> PlanSetKind? {
        guard guidedExerciseID == exerciseID else { return nil }
        return guided?.currentKind
    }

    /// Moves the guided session to whichever exercise the lifter opened, so
    /// training out of order is a tap rather than a wrong prescription.
    func focusGuidedSession(on exerciseID: UUID) {
        guard guided != nil, let draft,
              let index = draft.exercises.firstIndex(where: { $0.id == exerciseID })
        else { return }
        guided?.select(exerciseIndex: index)
    }

    func addExercise(refID: String, name: String, equipment: String? = nil) {
        edit { $0.addExercise(refID: refID, name: name, equipment: equipment) }
    }

    /// `side` is the limb the set was actually done on — what the lifter left
    /// the control on, which starts at `suggestedSide(for:)`. It is stored on
    /// the set, because the log records what happened while the plan only
    /// asked; and it is what the guided session counts, so an each-side
    /// exercise's next set is offered on the side that is now behind.
    func logSet(to exerciseID: UUID, weight: Double, reps: Int, rpe: Double? = nil,
                side: PlanSide? = nil) {
        let weightKg = unit.toKilograms(weight)
        edit { draft in
            guard let setID = draft.appendSet(to: exerciseID, weightKg: weightKg,
                                              reps: reps, rpe: rpe, side: side) else { return }
            draft.completeSet(setID)
        }
        // This tick closes the set before's window, if its 20 seconds were
        // not up yet, and opens this set's.
        updateSetHeartRates()
        scheduleHeartRateCheck()

        // Rest is the one the set just performed prescribed — not the next
        // set's, and not the next exercise's. `recordSet(on:)` also advances
        // the position, and the next exercise when this one's sets are done.
        // Set types change the rest, not where it comes from: none inside a
        // superset round or before a drop set, 15 seconds before rest-pause
        // (LIFT for iPhone's `SessionRest`, ported into `GuidedSession`).
        var prescribedRest: Int?
        var rest = GuidedSession.Rest.full
        if guidedExerciseID == exerciseID {
            prescribedRest = guided?.recordSet(on: side)?.restSeconds
            rest = guided?.restAfterLastSet ?? .full
        }
        restCue = nil
        switch rest {
        case .full:
            restTimer.interval = TimeInterval(prescribedRest ?? Self.defaultRestSeconds)
            restTimer.start()
        case .short(let seconds):
            restTimer.interval = TimeInterval(seconds)
            restTimer.start()
        case .none(let cue):
            // A set with no rest after it also ends a rest still running,
            // as on the phone: the lifter is already on the next set.
            restTimer.stop()
            restCue = cue
        }
    }

    func finishWorkout() {
        // A second tap on a Finish confirmation still on screen for a frame
        // must not end the HealthKit session again or queue anything.
        guard let current = draft, !current.isFinished else { return }
        // Every window still open closes here, with what has been measured
        // so far, and before `finish()`: a finished draft takes no figures,
        // so the session sent is the session kept.
        updateSetHeartRates(finishing: true)
        heartRateCheck?.cancel()
        heartRateCheck = nil
        edit { $0.finish() }
        restTimer.stop()
        // Ends the HealthKit session and hands back the two numbers the
        // phone gets. `nil` when nothing was ever measured — a simulator, a
        // refused permission — and the envelope then omits the key rather
        // than reporting a heart rate of zero.
        let sessionHeartRate = heartRate?.finish()
        if let draft {
            // The whole workout travels, not a notification that one
            // happened: the phone may not have been reachable for a single
            // set of it. See `FinishedSession`.
            enqueue(.sessionFinished, for: draft,
                    session: draft.finishedSession(), heartRate: sessionHeartRate)
        }
        guided = nil
        restCue = nil
        // Back to the start screen. `RootView` shows the workout for as long
        // as there is a draft, and this used to leave it set: after Finish
        // the watch stayed on the Summary page, with no way back to Start
        // Workout, Log Food, Start Run or Export short of quitting the app,
        // and a second tap on Finish queued a second SESSION_FINISHED
        // without the heart rate, replacing the one that had it. The
        // finished workout is kept in `store`, and its SESSION_FINISHED in
        // the outbox, both of which is all that ever read it afterwards.
        draft = nil
    }

    // MARK: - Heart rate per set

    private var heartRateCheck: Task<Void, Never>?

    /// Writes the figure of every set whose window has closed
    /// (`SetHeartRate`), from the readings the recorder holds. Called when
    /// readings arrive, when a set is logged, 20 seconds after one is, and
    /// at Finish for any window still open. With no HealthKit, no readings
    /// or nothing new, it changes nothing.
    private func updateSetHeartRates(finishing: Bool = false) {
        guard var current = draft, !current.isFinished,
              let samples = heartRate?.samples, !samples.isEmpty else { return }
        let figures = current.heartRateUpdates(samples: samples, now: .now, finishing: finishing)
        guard current.recordHeartRates(figures) else { return }
        // Kept the way an edit is kept, but not sent as one: a figure is not
        // a revision (`WorkoutDraft.recordHeartRates`). It reaches the phone
        // inside `SESSION_FINISHED`.
        draft = current
        store.store(current)
    }

    /// The set just logged closes its own window 20 seconds from now if no
    /// tick comes first. Readings arriving afterwards would also close it,
    /// but a watch that delivers nothing new in that time still gets its
    /// figure on time. Only the newest set needs one: a newer tick closes
    /// every window before it.
    private func scheduleHeartRateCheck() {
        heartRateCheck?.cancel()
        heartRateCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SetHeartRate.afterTick + 1))
            guard !Task.isCancelled else { return }
            self?.updateSetHeartRates()
        }
    }

    // MARK: - Rest alert

    private var restAlert: Task<Void, Never>?

    /// One haptic when the rest runs out, wherever the lifter is in the app.
    /// A lifting `HKWorkoutSession` keeps the process running wrist-down, so
    /// the sleeping task still fires. Rescheduled on every change to
    /// `restTimer`; a stop or a fresh start cancels the one before.
    private func scheduleRestAlert() {
        restAlert?.cancel()
        restAlert = nil
        guard restTimer.isRunning, let remaining = restTimer.remaining(), remaining > 0 else { return }
        let startedAt = restTimer.startedAt
        restAlert = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled, let self,
                  self.restTimer.isRunning, self.restTimer.startedAt == startedAt
            else { return }
            WKInterfaceDevice.current().play(.notification)
        }
    }

    private static func storedUnit<U: RawRepresentable>(_ key: String, _ fallback: U) -> U
    where U.RawValue == String {
        UserDefaults.standard.string(forKey: key).flatMap(U.init(rawValue:)) ?? fallback
    }

    // MARK: - Plans

    /// Asks the phone for today's plan. Fire and forget: the answer arrives
    /// as a `PLAN_PUSHED` whenever the phone next has a chance to send one,
    /// which may be after the app is suspended, so nothing here waits.
    ///
    /// Automatic triggers go through `PlanRequestGate`, so the app becoming
    /// active and the phone becoming reachable in the same moment ask once.
    /// `force` is for the lifter's own tap, which always asks.
    func requestPlan(force: Bool = false) {
        guard planRequests.shouldRequest(reachable: transport.isReachable, now: .now, force: force)
        else { return }
        transport.sendNow(SyncEnvelope(
            event: .planRequest,
            workoutID: UUID(),
            revision: 1,
            updatedAt: .now,
            origin: .watchOS
        ), onQueued: { [weak self] in
            Task { @MainActor in self?.planRequests.liveRequestFellBackToQueue() }
        })
    }

    /// Applies a local edit, persists it, and tells the phone — in that order,
    /// so a failed send never costs the user their set.
    private func edit(_ change: (inout WorkoutDraft) -> Void) {
        guard var current = draft else { return }
        let revisionBefore = current.revision
        change(&current)
        guard current.revision != revisionBefore else { return }
        draft = current
        store.store(current)
        enqueue(.workoutEdited, for: current)
    }

    // MARK: - Synchronization

    private func enqueue(_ event: SyncEnvelope.Event, for workout: WorkoutDraft,
                          session: FinishedSession? = nil,
                          heartRate: SessionHeartRate? = nil) {
        enqueue(event, workoutID: workout.id, revision: workout.revision,
                updatedAt: workout.updatedAt, session: session, heartRate: heartRate)
    }

    /// Entry point for sync notifications that don't originate from a
    /// `WorkoutDraft` — currently just `OutdoorActivityLibrary.finish(_:)`.
    ///
    /// `OutdoorActivityLibrary` has no `SyncOutbox`/`PhoneSyncTransport` of
    /// its own and deliberately doesn't get one: `WCSession` supports exactly
    /// one delegate per process, and `PhoneSyncTransport` claims that slot in
    /// its initializer, so a second instance built from `WCSession.default`
    /// would silently steal reachability/message callbacks away from this
    /// model's transport rather than adding a second listener. Routing
    /// through this model's existing outbox/transport (it holds the app's
    /// only `PhoneSyncTransport`, injected once from `LiftWatchApp`) avoids
    /// standing up that conflict for one notification event.
    func enqueueOutdoorActivityFinished(id: UUID, revision: Int, updatedAt: Date) {
        enqueue(.outdoorActivityFinished, workoutID: id, revision: revision, updatedAt: updatedAt)
    }

    /// Sends a food to the phone: the phone computes and persists the actual
    /// `FoodEntry`, so there is nothing here to reconcile a revision against.
    /// `workoutID` is a fresh, one-shot UUID (per `FoodLogPayload`'s doc
    /// comment) — since it is unique per call, `SyncOutbox`'s per-`workoutID`
    /// collapsing never merges two distinct food logs together.
    ///
    /// Returns that id. The phone acknowledges a stored food with a
    /// `WORKOUT_SYNC_ACK` carrying it, which is what takes the food back out
    /// of the standalone log (`recordLocally(syncID:)`, `receive(_:)`).
    @discardableResult
    func enqueueFoodLogged(foodRefID: String, amountGrams: Double, meal: FoodLogMeal,
                           loggedAt: Date = .now) -> UUID {
        let syncID = UUID()
        let payload = FoodLogPayload(foodRefID: foodRefID, amountGrams: amountGrams,
                                      meal: meal.rawValue, loggedAt: loggedAt)
        enqueue(.foodLogged, workoutID: syncID, revision: 1, updatedAt: loggedAt, foodLog: payload)
        return syncID
    }

    /// Records a food in the retained local log. Called alongside
    /// `enqueueFoodLogged`, with the id it returned, when a `foodRefID`
    /// exists — the entry then leaves the log once the phone acknowledges
    /// it — and on its own, with no id, when the food came from the bundled
    /// library and never goes to the phone at all.
    func recordLocally(food: WatchFood, grams: Double, meal: FoodLogMeal,
                       loggedAt: Date = .now, syncID: UUID? = nil) {
        foodLog.append(LoggedFood(food: food, grams: grams, meal: meal,
                                  loggedAt: loggedAt, syncID: syncID))
        // The one place a food with known macros is kept, library and phone
        // list alike. The face's own ledger outlives the log above, which
        // forgets the food on export or acknowledgement.
        faceFeed.recordFood(food, grams: grams, loggedAt: loggedAt, syncID: syncID)
    }

    /// Tells the face what the session looks like now, once per main-actor
    /// turn however many of the draft, the guided position and the rest timer
    /// changed together. Complications cannot tick, so what is published is the
    /// rest's end time, never seconds left.
    private func scheduleFacePublish() {
        guard !facePublishPending else { return }
        facePublishPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.facePublishPending = false
            self.faceFeed.publishWorkout(
                WorkoutFaceBuilder.snapshot(draft: self.draft, guided: self.guided, rest: self.restTimer,
                                            unit: self.unit, rir: self.showsRIR, now: .now))
        }
    }

    private func enqueue(_ event: SyncEnvelope.Event, workoutID: UUID, revision: Int,
                          updatedAt: Date, foodLog: FoodLogPayload? = nil,
                          session: FinishedSession? = nil,
                          heartRate: SessionHeartRate? = nil) {
        let envelope = SyncEnvelope(
            event: event,
            workoutID: workoutID,
            revision: revision,
            updatedAt: updatedAt,
            origin: .watchOS,
            foodLog: foodLog,
            session: session,
            heartRate: heartRate
        )
        // On disk before it is handed to any transport, and before the
        // in-memory queue that dies with the app. A session is written here
        // first precisely because everything after this point can fail
        // silently.
        if event == .sessionFinished { unsentSessions.record(envelope) }
        outbox.enqueue(envelope)
        flushOutbox()
    }

    /// Always attempts delivery, regardless of current reachability —
    /// `PhoneSyncTransport.send` uses `transferUserInfo`, which the OS queues
    /// and delivers once the phone comes back in range, even across this app
    /// being suspended or terminated in the meantime. Gating this on
    /// `transport.isReachable` (as this used to) would only have delayed
    /// delivery to the next explicit flush trigger for no benefit, since the
    /// in-memory `SyncOutbox` itself is what can't survive termination — the
    /// OS-level queue `transferUserInfo` hands off to can.
    private func flushOutbox() {
        guard !outbox.isEmpty else { return }
        // Entries stay queued until the phone acknowledges the revision; a send
        // that silently fails must not look like a delivery. `.foodLogged` is
        // the one exception: it's a one-shot request with nothing to
        // reconcile (see `enqueueFoodLogged`'s doc comment), so it is removed
        // right after sending, or it would resend on every later flush. Its
        // acknowledgement matters to the standalone log, not to this queue:
        // the OS queue behind `transferUserInfo` already holds it durably.
        //
        // A food goes by `sendNow`: `sendMessage` when the phone is reachable,
        // so it is in LIFT for iPhone — and acknowledged, and out of the
        // standalone log — within a second or two rather than whenever the
        // OS gets round to the queue, falling back to `transferUserInfo`
        // otherwise. The phone ignores a food id it has already stored, so a
        // message that arrived but reported an error, and was then queued as
        // well, is not logged twice.
        //
        // Everything else is handed over once per revision (`unsent`,
        // `markHandedOver`): `transferUserInfo`'s own queue keeps it from
        // there, and handing it over again on every flush only queued
        // duplicates. A transfer that finishes with an error is handed over
        // again on the next flush (`onTransferFailed`).
        //
        // A finished session goes by `sendNow` as well, and stays queued.
        // It is the thing the lifter expects to see when they pick the
        // phone up, so a phone that is reachable right now should have it
        // in a second or two rather than whenever the OS gets round to the
        // queue; an unreachable one falls back to `transferUserInfo` and
        // loses nothing. Sending it twice is safe — the phone stores a
        // session id once and acknowledges it again — and unlike a food it
        // stays in this queue, and in `unsentSessions`, until that
        // acknowledgement arrives.
        for envelope in outbox.unsent {
            switch envelope.event {
            case .foodLogged:
                transport.sendNow(envelope)
                outbox.remove(workoutID: envelope.workoutID)
            case .sessionFinished:
                transport.sendNow(envelope)
                outbox.markHandedOver(envelope)
            default:
                transport.send(envelope)
                outbox.markHandedOver(envelope)
            }
        }
    }

    /// Ticks or unticks a shopping line here at once and tells the phone,
    /// by the fast path when it is awake and the queue otherwise. The phone's
    /// next push is the truth: a tick it refused comes back unticked.
    func toggleShoppingLine(_ key: String) {
        guard let tick = shoppingList.toggle(key, now: .now) else { return }
        transport.sendNow(SyncEnvelope(event: .shoppingTick, workoutID: UUID(), revision: 1,
                                       updatedAt: tick.at, origin: .watchOS, shoppingTick: tick))
    }

    private func receiveApplicationContext(_ context: [String: Any]) {
        // The day feed first, and whether or not the snapshot below decodes:
        // goals and totals are separate keys in the same dictionary.
        faceFeed.receive(context: context)
        // Units next, for the same reason.
        if let raw = DisplayUnitsContext.weightUnit(in: context),
           let received = WeightUnit(rawValue: raw), received != unit {
            unit = received
        }
        if let raw = DisplayUnitsContext.distanceUnit(in: context),
           let received = DistanceUnit(rawValue: raw), received != distanceUnit {
            distanceUnit = received
        }
        guard let snapshot = try? RecentFoodsSnapshot(messageBody: context) else { return }
        recentFoodsSnapshot = snapshot
        foodSnapshotStore.save(snapshot)
    }

    /// Accepts a pushed plan under the contract's own conflict rule: a newer
    /// revision for the same plan replaces what is held, the same or an older
    /// one is ignored. A different plan id always replaces — the phone
    /// decides what today is, and the watch does not argue about it.
    ///
    /// A plan that lands mid-session is stored but does not disturb the
    /// session in progress: `GuidedSession` is built once, at start, so a
    /// coach editing a routine while someone is under a bar cannot move
    /// their position or change the set they are about to log. It takes
    /// effect the next time a planned workout is started.
    private func receivePlan(_ envelope: SyncEnvelope) {
        guard let pushed = envelope.plan else { return }
        // A queued push can arrive a day late. It is not today's plan, and
        // accepting it would replace one that is.
        guard pushed.isScheduled(for: .now) else { return }
        if envelope.workoutID == planID, envelope.revision <= planRevision { return }
        planID = envelope.workoutID
        planRevision = envelope.revision
        plan = pushed
        if showsRIR != pushed.showsRIR { showsRIR = pushed.showsRIR }
    }

    private func receive(_ envelope: SyncEnvelope) {
        switch envelope.event {
        case .workoutSyncAck:
            outbox.acknowledge(envelope)
            // The phone has stored the session under this id, so it can
            // stop being offered. Until this arrives the watch keeps it,
            // whatever any transport reported: a send is not a receipt.
            unsentSessions.acknowledge(envelope)
            // The phone acknowledges a stored `FOOD_LOGGED` the same way,
            // under the food's one-shot id. It is in LIFT for iPhone now, so
            // it leaves the standalone log, or an export would count it a
            // second time. A workout's id matches nothing there.
            foodLog.acknowledge(syncID: envelope.workoutID)
            // The face's ledger marks it rather than removes it: the phone's
            // next total counts it, and until then it still counts here.
            faceFeed.acknowledgeFood(syncID: envelope.workoutID, at: envelope.updatedAt)
        case .foodLogged:
            // The phone never echoes this back — it refreshes the watch via a
            // separate, non-`SyncEnvelope` channel (`RecentFoodsSnapshot` via
            // `updateApplicationContext`, see `RecentFoodsSnapshotStore`).
            // This case exists only so the switch stays exhaustive.
            break
        case .planPushed:
            receivePlan(envelope)
        case .planRequest:
            // Watch -> phone only. Nothing here asks this watch for a plan.
            break
        case .shoppingListPushed:
            if let list = envelope.shoppingList { shoppingList.receive(list) }
        case .shoppingTick:
            // Watch -> phone only.
            break
        case .workoutEdited, .sessionFinished, .outdoorActivityFinished:
            // The envelope is a notification, not the workout. A full snapshot
            // fetch belongs here once the phone exposes one; until then the
            // revision is recorded so the outbox does not resend needlessly.
            // (In practice the watch only ever sends `.outdoorActivityFinished`,
            // never receives it back, but the switch must stay exhaustive.)
            outbox.acknowledge(
                SyncEnvelope(event: .workoutSyncAck, workoutID: envelope.workoutID,
                             revision: envelope.revision, updatedAt: envelope.updatedAt,
                             origin: .watchOS)
            )
        }
    }
}
