import Foundation
import WatchConnectivity
import SwiftData
import WidgetKit
import LiftCore
import LiftSync

/// The phone's only `WCSessionDelegate` — mirrors the watch's own
/// `PhoneSyncTransport` on the other end of the same wire format. Decodes
/// every incoming `SyncEnvelope` and dispatches on `event`; only
/// `.foodLogged` does anything today, but the dispatch structure exists so
/// a future watch-originated feature adds a case, not new plumbing.
final class WatchSyncReceiver: NSObject, WCSessionDelegate {

    /// The one instance the running app actually uses, built against the
    /// same `mainContext` every view already writes through via
    /// `.modelContainer(LiftStore.shared)` in `LiftApp`. This is the only
    /// place in the codebase that needs "notify another subsystem after a
    /// write" — there's no existing NotificationCenter or delegate-callback
    /// convention for that here, but there IS an existing convention for
    /// "the one shared instance of a thing": `LiftStore.shared`. A static
    /// `shared` matches that shape and lets every phone-originated logging
    /// call site (`FoodSearchView`, `FoodView.logAgain`, `CookView`'s
    /// planned-meal logging) reach it without LiftApp having to hand out a
    /// reference through the view hierarchy.
    ///
    /// Set once via `activate(context:)`, from `LiftApp`, rather than a
    /// plain `static let` initialized with `LiftStore.shared.mainContext`
    /// right here: `ModelContainer.mainContext` is `@MainActor`-isolated,
    /// and a static property initializer's own context is not implicitly
    /// isolated to the main actor, so that read has to happen somewhere
    /// that already is — `LiftApp.init()`, which SwiftUI's `App` protocol
    /// itself declares `@MainActor`.
    static private(set) var shared: WatchSyncReceiver?

    private let context: ModelContext
    private let defaults: UserDefaults
    /// Each watch set's heart rate and each session's pair, beside the store.
    /// `.shared` from `activate`; never a default, for the reason the
    /// importer's is not one.
    private let heartRates: WorkoutHeartRateStore
    /// Where an outgoing envelope goes. `nil` is WatchConnectivity
    /// (`sendOverSession`); a test passes a closure to see what was sent,
    /// since no `WCSession` activates in a unit test process.
    private let sender: ((SyncEnvelope) -> Void)?
    /// Where an outgoing application context goes. `nil` is
    /// `WCSession.updateApplicationContext`; a test passes a closure to see
    /// what was pushed, and it also turns on the day feed's observers.
    private let contextSender: (([String: Any]) -> Void)?
    /// The goals last seen, so a change to any other default is not a push.
    private var seenGoals: DayGoals?

    init(context: ModelContext, defaults: UserDefaults = .standard,
         heartRates: WorkoutHeartRateStore,
         sender: ((SyncEnvelope) -> Void)? = nil,
         contextSender: (([String: Any]) -> Void)? = nil) {
        self.context = context
        self.defaults = defaults
        self.heartRates = heartRates
        self.sender = sender
        self.contextSender = contextSender
        super.init()
        heartRates.absorbLegacyPair(from: defaults)
        // The app's receiver only: a test's sends what it is asked to.
        if sender == nil { observeShoppingList() }
        if sender == nil || contextSender != nil { observeDayFeed() }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    /// Installs `.shared`. Called once, from `LiftApp.init()`, at launch.
    @MainActor
    static func activate(context: ModelContext) {
        shared = WatchSyncReceiver(context: context, heartRates: .shared)
    }

    // WatchConnectivity delivers this on a background serial queue, not the
    // main actor. `pushRecentFoodsSnapshot()` is `@MainActor` (it reads
    // `context`, a `@MainActor`-isolated `ModelContext`), so hop explicitly
    // rather than calling it synchronously from here.
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in
            pushRecentFoodsSnapshot()
            // The watch asks for a plan when it becomes active, but it can
            // only ask once this session is up on both ends; pushing here
            // covers the case where the watch app woke first and its
            // request arrived before there was anyone to hear it.
            pushTodaysPlan()
            pushShoppingList(force: true)
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        deliver(userInfo)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        deliver(message)
    }

    private func deliver(_ body: [String: Any]) {
        // `SyncEnvelope(messageBody:)` (Task 1) decodes with the type's own
        // `.iso8601`-configured decoder — a plain `JSONDecoder()` here would
        // fail on every `updatedAt`/`loggedAt` string the watch actually
        // sends.
        guard let envelope = try? SyncEnvelope(messageBody: body) else { return }
        Task { @MainActor in
            await handle(envelope)
        }
    }

    /// `internal`, not `private`, so tests can drive dispatch directly
    /// without going through `WCSession` message delivery at all.
    @MainActor
    @discardableResult
    func handle(_ envelope: SyncEnvelope) async -> Bool {
        switch envelope.event {
        case .foodLogged:
            return await handleFoodLogged(envelope)
        case .planRequest:
            // The watch asks on becoming active, which is exactly when it
            // needs an answer, so this pushes immediately rather than
            // waiting for some later trigger. The shopping list goes too: an
            // opening watch app is the moment its list should be current.
            pushShoppingList(force: true)
            return pushTodaysPlan()
        case .sessionFinished:
            return handleSessionFinished(envelope)
        case .planPushed:
            // Phone -> watch only. Receiving one means the watch echoed our
            // own push back, which nothing does; ignore rather than act on
            // a plan this device is the author of.
            return false
        case .shoppingTick:
            return handleShoppingTick(envelope)
        case .shoppingListPushed:
            // Phone -> watch only, like `.planPushed`.
            return false
        case .workoutEdited, .workoutSyncAck, .outdoorActivityFinished:
            return false // no phone-side handler yet for these
        }
    }

    // MARK: - The day feed

    /// Pushes the day when the store saves a change to it (a food written
    /// anywhere: Log, Cook, Road, an import, the watch), when a goal changes,
    /// and when the day turns. A save that leaves the day as it was sends
    /// nothing.
    private func observeDayFeed() {
        seenGoals = WatchDayFeed.goals(defaults: defaults)
        let center = NotificationCenter.default
        center.addObserver(forName: ModelContext.didSave, object: context, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.pushDayFeedIfChanged() }
        }
        // Cheap first: only the goals, and only when they moved, so the many
        // other defaults this app writes cost a comparison and nothing else.
        center.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let goals = WatchDayFeed.goals(defaults: self.defaults)
                guard goals != self.seenGoals else { return }
                self.seenGoals = goals
                _ = self.pushDayFeedIfChanged()
            }
        }
        center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.pushDayFeedIfChanged() }
        }
    }

    /// Sends the whole context when the day differs from the last one sent,
    /// or always with `force` (the app coming to the front). Every push
    /// carries items, units and the day together, because
    /// `updateApplicationContext` replaces the dictionary.
    @MainActor
    @discardableResult
    func pushDayFeedIfChanged(force: Bool = false, today: String = DayKey.today) -> Bool {
        guard canPushContext else { return false }
        let now = Date.now
        let changed = WatchDayFeed.needsPush(goals: WatchDayFeed.goals(defaults: defaults),
                                             totals: WatchDayFeed.totals(in: context, today: today, now: now,
                                                                         watchFoodIDs: storedWatchFoodIDs()),
                                             defaults: defaults)
        guard force || changed else { return false }
        pushRecentFoodsSnapshot(stamp: now, today: today)
        return true
    }

    /// The watch-logged foods this phone has stored, newest last, as many as the
    /// watch could still be waiting to hear about. The totals name them so a watch
    /// that gets the totals before the acknowledgement does not count a food twice.
    private func storedWatchFoodIDs() -> [UUID] {
        WatchFoodLogReceipts.recent(in: defaults)
    }

    private var canPushContext: Bool {
        contextSender != nil || (WCSession.isSupported() && WCSession.default.activationState == .activated)
    }

    // MARK: - The shopping list

    /// Pushes the list whenever the store saves a change to it -- a meal
    /// planned or moved, a line added, removed or noted, a tick, Clear ticks
    /// -- and when the day turns, because yesterday's meals leave the list at
    /// midnight. A save that leaves the list as it was sends nothing.
    private func observeShoppingList() {
        let center = NotificationCenter.default
        center.addObserver(forName: ModelContext.didSave, object: context, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.pushShoppingList() }
        }
        center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.pushShoppingList() }
        }
    }

    /// Sends the list as the phone's Shopping screen shows it, grouped by
    /// aisle (`ShoppingWatchSync`). Unless `force`, only when it differs from
    /// the last list sent. Called on activation, when the app comes to the
    /// front, when the watch app opens (`PLAN_REQUEST`), after a tick from
    /// the watch, and on every save and day change (`observeShoppingList`).
    @MainActor
    @discardableResult
    func pushShoppingList(force: Bool = false, today: String = DayKey.today, now: Date = .now) -> Bool {
        if sender == nil {
            guard WCSession.isSupported(), WCSession.default.activationState == .activated,
                  WCSession.default.isWatchAppInstalled else { return false }
        }
        let snapshot = ShoppingWatchSync.snapshot(in: context, today: today, now: now)
        let changed = ShoppingWatchSync.needsPush(snapshot, defaults: defaults)
        guard force || changed else { return false }
        send(SyncEnvelope(event: .shoppingListPushed, workoutID: UUID(), revision: 1,
                          updatedAt: now, origin: .ios, shoppingList: snapshot))
        return true
    }

    /// A line ticked or unticked on the watch: applied as the person's own
    /// tick when it is newer than this phone's last change to it, then the
    /// list goes back either way, so a refused tick is corrected on the watch.
    @MainActor
    private func handleShoppingTick(_ envelope: SyncEnvelope) -> Bool {
        guard let tick = envelope.shoppingTick else { return false }
        let applied = ShoppingWatchSync.apply(tick, in: context, times: ShoppingTickTimes(defaults: defaults))
        pushShoppingList(force: true)
        return applied
    }

    // MARK: - Plans

    /// Builds today's plan and sends it to the watch, returning whether
    /// there was one to send. No plan today is not a failure — it is the
    /// watch's free-entry flow, unchanged, and sending an empty plan would
    /// replace that with an empty guided session.
    ///
    /// Called on activation, when the watch asks (`PLAN_REQUEST`), when a
    /// coach's plan link is accepted, and when the lifter sends a routine by
    /// hand from Routines.
    @MainActor
    @discardableResult
    func pushTodaysPlan(on date: Date = .now, defaults: UserDefaults = .standard) -> Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return false }
        guard let pushable = WatchPlanBuilder.todaysPlan(
            on: date,
            in: context,
            restSeconds: WatchPlanSettings.resolvedRestSeconds(in: defaults),
            defaults: defaults
        ) else { return false }

        var revisions = WatchPlanRevisions.load(from: defaults)
        let revision = revisions.revision(
            for: pushable.id,
            contentHash: WatchPlanRevisions.contentHash(of: pushable.plan)
        )
        revisions.save(to: defaults)

        send(SyncEnvelope(
            event: .planPushed,
            workoutID: pushable.id,
            revision: revision,
            updatedAt: .now,
            origin: .ios,
            plan: pushable.plan
        ))
        return true
    }

    /// The watch app is this app's companion (`Watch/`, embedded at
    /// `Lift.app/Watch/LiftWatch.app`), which is what makes the two `WCSession`
    /// peers. It was a separate `WKWatchOnly` app until 2026-09, and on a
    /// paired simulator pair this side then reported
    /// `isWatchAppInstalled == false` and nothing it sent arrived; as a
    /// companion both sides report the other installed, and a plan, the
    /// recent-foods context and a food all make the round trip.
    ///
    /// One exception on the simulator only: `transferUserInfo` is never
    /// delivered between a paired iPhone and Apple Watch *simulator*, in
    /// either direction (Apple DTS: the watchOS Simulator does not support
    /// it; the payload reaches the peer's `wcd` and is dropped there). So on
    /// a simulator only the `sendMessage` fast path below is seen to work,
    /// and the queued path can only be checked on real devices.
    ///
    /// `transferUserInfo` is the delivery that matters: the OS queues it and
    /// hands it over when the watch is next in range, which is the whole
    /// point — a plan pushed while the watch is on a charger in another room
    /// must still be there when it is picked up. `sendMessage` is only a
    /// fast path for a watch that is awake right now, and its failure falls
    /// back to the queue rather than dropping the plan.
    private func send(_ envelope: SyncEnvelope) {
        if let sender {
            sender(envelope)
        } else {
            Self.sendOverSession(envelope)
        }
    }

    private static func sendOverSession(_ envelope: SyncEnvelope) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              let body = try? envelope.messageBody() else { return }
        let session = WCSession.default
        guard session.isReachable else {
            session.transferUserInfo(body)
            return
        }
        session.sendMessage(body, replyHandler: nil) { _ in
            session.transferUserInfo(body)
        }
    }

    // MARK: - A finished session

    /// A workout the watch logged, stored as an ordinary workout, and the
    /// session's heart rate.
    ///
    /// **The session** arrives whole — every exercise, every set, its weight,
    /// reps, RPE, warmup flag and side — so nothing depends on this phone
    /// having been reachable while it was being trained. What to do with it
    /// is `WatchSessionImporter`'s, not this delegate's: a new session is
    /// stored, a repeat is not stored twice, and a newer revision replaces an
    /// earlier import only while this phone has not edited it since.
    ///
    /// **Acknowledged** under the session's own id, exactly as a food is, and
    /// for the same reason: until the acknowledgement the watch keeps the
    /// session in its own durable log and offers it again on every launch,
    /// because a send is not a receipt. Every outcome this phone has decided
    /// about is acknowledged — including a conflict it resolved in its own
    /// favour, and a payload with nothing in it — and a failed write is not,
    /// so the watch goes on holding what this phone could not store.
    ///
    /// **The heart rate** -- each set's figure and the session's average and
    /// max -- is kept beside the store rather than on the rows, by the
    /// importer as it stores them (`WorkoutHeartRates`): `SetEntry` and
    /// `WorkoutDay` are versioned models, and a column is a schema version.
    /// The samples themselves are in HealthKit already, written by the watch
    /// as part of its own workout.
    @MainActor
    @discardableResult
    private func handleSessionFinished(_ envelope: SyncEnvelope) -> Bool {
        // A `SESSION_FINISHED` from a watch build that predates the payload
        // is what it always was: a notification, with nothing to store and
        // nothing to acknowledge. Its heart rate has no day to belong to.
        guard envelope.session != nil else { return false }

        let outcome = WatchSessionImporter.apply(envelope, in: context, defaults: defaults,
                                                 heartRates: heartRates)
        guard outcome != .failed else { return false }
        acknowledge(envelope)
        guard outcome == .stored else { return outcome == .duplicate }
        WidgetCenter.shared.reloadAllTimelines()
        return true
    }

    /// Stores a food the watch logged, once, and tells the watch it has.
    ///
    /// **Once**: the envelope's `workoutId` is the food's one-shot id, and an
    /// id already stored is not stored again. The watch sends a food by
    /// `sendMessage` when this phone is reachable and falls back to
    /// `transferUserInfo` if that reports an error, and an error does not
    /// prove the message was not delivered.
    ///
    /// **Tells the watch**: a `WORKOUT_SYNC_ACK` under the same id, revision
    /// and all, the way `FOOD_LOGGED` already borrows the workout fields.
    /// That takes the food out of the watch's standalone log, which it keeps
    /// until then in case this phone never receives it; left there, a QR
    /// export of that log would put the meal into the web app a second time.
    /// A repeat is acknowledged again, since the first acknowledgement may
    /// be the thing that was lost. An older watch build files the
    /// acknowledgement under its outbox, finds no such workout, and ignores
    /// it.
    @MainActor
    @discardableResult
    private func handleFoodLogged(_ envelope: SyncEnvelope) async -> Bool {
        if WatchFoodLogReceipts.contains(envelope.workoutID, in: defaults) {
            let stamp = Date()
            pushRecentFoodsSnapshot(stamp: stamp)
            acknowledge(envelope, stamp: stamp)
            return true
        }
        guard let payload = envelope.foodLog,
              let mealType = MealType(rawValue: payload.meal.lowercased())
        else { return false }
        // A remembered food whose barcode was forgotten no longer resolves,
        // but the entries already logged against it still hold its name and
        // nutrition, and the watch's list is built from exactly those. Only
        // a barcode ref falls back: a deleted recipe or an unknown id stays
        // a food this phone declines (and the watch keeps).
        var resolved = await FoodRefResolver.nutrition(for: payload.foodRefID, grams: payload.amountGrams, context: context)
        if resolved == nil, payload.foodRefID.hasPrefix("barcode:") {
            resolved = FoodRefResolver.storedNutrition(for: payload.foodRefID, grams: payload.amountGrams, context: context)
                ?? FoodRefResolver.brandedNutrition(for: payload.foodRefID, grams: payload.amountGrams)
        }
        guard let resolved else { return false }

        // Asked again after the await: a second copy of this food (the
        // message and its queued fallback, arriving together) can have been
        // stored while this one was being resolved. Nothing below suspends,
        // so on the main actor this check and `record` cannot be split.
        if WatchFoodLogReceipts.contains(envelope.workoutID, in: defaults) {
            let stamp = Date()
            pushRecentFoodsSnapshot(stamp: stamp)
            acknowledge(envelope, stamp: stamp)
            return true
        }

        let entry = FoodEntry(
            foodRefID: payload.foodRefID,
            name: resolved.name,
            quantity: payload.amountGrams,
            servingUnit: "g",
            amountGrams: payload.amountGrams,
            nutrition: resolved.nutrition,
            mealType: mealType,
            loggedAt: payload.loggedAt
        )
        context.insert(entry)
        do {
            try context.save()
        } catch {
            // Not stored, so not acknowledged: the watch keeps the food
            // exportable, which is the point of asking before it lets go.
            context.delete(entry)
            return false
        }
        WatchFoodLogReceipts.record(envelope.workoutID, in: defaults)
        WidgetCenter.shared.reloadAllTimelines()
        // The day first, then the acknowledgement, **under one stamp**: the
        // watch counts a food it logged until it holds totals no older than
        // the acknowledgement, so the totals this food is in must be sent
        // before the receipt that releases it.
        let stamp = Date()
        pushRecentFoodsSnapshot(stamp: stamp)
        acknowledge(envelope, stamp: stamp)
        return true
    }

    @MainActor
    private func acknowledge(_ envelope: SyncEnvelope, stamp: Date = .now) {
        send(SyncEnvelope(
            event: .workoutSyncAck,
            workoutID: envelope.workoutID,
            revision: envelope.revision,
            updatedAt: stamp,
            origin: .ios
        ))
    }

    /// Pushed on activation and after every watch-originated food log, so
    /// the watch's local cache stays reasonably fresh. Also called from
    /// every phone-originated logging call site (`FoodSearchView.log`,
    /// `FoodView.logAgain`, `CookView`'s planned-meal logging) — see those
    /// files for the call — so a phone-logged food reaches the watch's
    /// cache immediately rather than waiting for some unrelated sync event.
    @MainActor
    func pushRecentFoodsSnapshot(stamp: Date = .now, today: String = DayKey.today) {
        guard canPushContext else { return }
        let recent = RecentFoodsQuery.recent(context: context, limit: 20)
        let snapshot = Self.makeSnapshot(from: recent, generatedAt: stamp)
        guard let dict = try? snapshot.messageBody() else { return }
        // The kg/lb and mi/km settings ride along, so the watch shows a
        // kilogram lifter kilograms. Display only: weights travel in kg.
        let units = UserDefaults.standard
        let withUnits = DisplayUnitsContext.adding(
            weightUnit: units.string(forKey: "weightUnit") ?? WeightUnit.pounds.rawValue,
            distanceUnit: units.string(forKey: "distanceUnit") ?? DistanceUnit.miles.rawValue,
            to: dict)
        // The day rides in every push: goals only while one is set, totals as
        // of `stamp`. Recording the hash here keeps a push from any trigger
        // from being followed by a duplicate when the store next saves.
        let goals = WatchDayFeed.goals(defaults: defaults)
        let totals = WatchDayFeed.totals(in: context, today: today, now: stamp,
                                         watchFoodIDs: storedWatchFoodIDs())
        _ = WatchDayFeed.needsPush(goals: goals, totals: totals, defaults: defaults)
        guard let withDay = try? DayFeedContext.adding(goals: goals, totals: totals, to: withUnits) else { return }
        if let contextSender {
            contextSender(withDay)
        } else {
            try? WCSession.default.updateApplicationContext(withDay)
        }
    }

    /// The pure phone -> watch mapping half of `pushRecentFoodsSnapshot()`,
    /// pulled out so it's testable without a real, activated `WCSession` —
    /// the `activationState == .activated` guard above never passes in a
    /// unit test process, so this was previously untested even though it's
    /// the exact contract the watch-side plan builds against. `internal`,
    /// not `private`, so `WatchSyncReceiverTests` can call it directly.
    static func makeSnapshot(from entries: [FoodEntry], generatedAt: Date = .now) -> RecentFoodsSnapshot {
        // A Road Food item has a stable id but nothing the watch can resolve
        // to grams and nutrition (`FoodRefResolver` knows reference foods,
        // recipes and remembered foods), so offering it there would be a tap that logs nothing.
        // The same for a drink from the barcode database: it was logged by
        // volume, and the watch only asks for grams.
        let items = entries
            .filter { !$0.foodRefID.isEmpty && !$0.foodRefID.hasPrefix(RoadFoodRanking.foodRefPrefix) }
            .filter { !($0.foodRefID.hasPrefix("barcode:") && $0.amountGrams == nil) }
            .map {
                RecentFoodsSnapshot.Item(foodRefID: $0.foodRefID, displayName: $0.displayName,
                                         lastAmountGrams: $0.amountGrams,
                                         nutritionPer100g: nutritionPer100g(of: $0))
            }
        return RecentFoodsSnapshot(items: items, generatedAt: generatedAt)
    }

    /// The entry's macros per 100 g, which the snapshot schema has carried
    /// (`nutritionPer100g`) since the watch learned to export its own food
    /// log, and which this app never filled in. Without them the watch cannot
    /// keep a food it logs from this list in its standalone log, so a food
    /// whose `FOOD_LOGGED` never reached this phone was in neither place;
    /// the watch counted it as "can't be exported yet. Update LIFT on your
    /// iPhone." With them, the watch keeps it until this app acknowledges it
    /// (`handleFoodLogged`).
    ///
    /// `nil` rather than a guess whenever the entry cannot say: no gram
    /// amount to divide by, or no fibre figure, because `WatchFood.fibre` is
    /// not optional and an unknown must never travel as a zero. `nutrition`
    /// is already scaled to the amount eaten, so dividing by `amountGrams`
    /// gives the per-100 g figure back.
    static func nutritionPer100g(of entry: FoodEntry) -> WatchFood? {
        guard let grams = entry.amountGrams, grams > 0, grams.isFinite,
              let fibre = entry.nutrition.fiberG else { return nil }
        let facts = entry.nutrition
        func per100(_ value: Double) -> Double { (value * 100 / grams * 100).rounded() / 100 }
        let values = [facts.calories, facts.proteinG, facts.fatG, facts.carbsG, fibre].map(per100)
        guard values.allSatisfy(\.isFinite) else { return nil }
        return WatchFood(name: entry.displayName, kcal: values[0], protein: values[1],
                         fat: values[2], carbs: values[3], fibre: values[4])
    }
}

// MARK: - Foods already stored

/// The one-shot ids of the watch-logged foods this phone has stored, so a
/// `FOOD_LOGGED` that arrives twice is stored once (`handleFoodLogged`).
///
/// `UserDefaults`, newest last, capped: a repeat arrives within seconds (a
/// message and its queued fallback) or, for a `transferUserInfo` the OS
/// replays, within days, and a watch logs a handful of foods a day, so the
/// last 500 cover months.
enum WatchFoodLogReceipts {
    static let defaultsKey = "watchFoodLogReceipts"
    static let capacity = 500

    static func contains(_ id: UUID, in defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: defaultsKey) ?? []).contains(id.uuidString)
    }

    /// The newest stored ids, oldest first. What the day's totals name for the
    /// watch: fifty cover any food it has not yet heard acknowledged, and keep
    /// the application context small.
    static func recent(limit: Int = 50, in defaults: UserDefaults = .standard) -> [UUID] {
        (defaults.stringArray(forKey: defaultsKey) ?? []).suffix(limit).compactMap(UUID.init(uuidString:))
    }

    static func record(_ id: UUID, in defaults: UserDefaults = .standard) {
        var ids = defaults.stringArray(forKey: defaultsKey) ?? []
        guard !ids.contains(id.uuidString) else { return }
        ids.append(id.uuidString)
        defaults.set(Array(ids.suffix(capacity)), forKey: defaultsKey)
    }
}
