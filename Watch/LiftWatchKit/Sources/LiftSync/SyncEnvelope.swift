import Foundation

/// The WatchConnectivity wire format between LIFT for iPhone and LIFT for
/// Apple Watch, defined by `Watch/contracts/workout-sync.schema.json`.
///
/// One definition, compiled into both apps: the phone links this module
/// (`LiftSync`) and so does the watch, through `LiftKit`. Until 2026-09 each
/// app carried its own hand-mirrored copy, in two repositories. The field
/// names and enum spellings are still a contract, because a phone and a
/// watch can run different builds: `SyncEnvelopeTests` pins them, and
/// `SchemaConformanceTests` checks them against the schema file in both
/// directions.
public struct SyncEnvelope: Codable, Equatable, Sendable {

    /// A closed enum on purpose: an event this build has never heard of
    /// throws at decode, and every transport here decodes with `try?`, so an
    /// older build *ignores* a newer one's event instead of failing. That is
    /// the schema's rule, and it only holds while new information arrives as
    /// new events and absent keys — never as a `null` in an existing one.
    public enum Event: String, Codable, CaseIterable, Sendable {
        case sessionFinished          = "SESSION_FINISHED"
        case workoutEdited            = "WORKOUT_EDITED"
        case workoutSyncAck           = "WORKOUT_SYNC_ACK"
        case outdoorActivityFinished  = "OUTDOOR_ACTIVITY_FINISHED"
        case foodLogged               = "FOOD_LOGGED"
        /// Phone -> watch: here is the workout to run. The envelope's
        /// `workoutID` is the plan's identity and `revision` is the plan's
        /// revision, so a re-push reconciles under the rule that already
        /// exists rather than a new one.
        case planPushed               = "PLAN_PUSHED"
        /// Watch -> phone: push me the current plan. Carries no payload;
        /// `workoutID` is a fresh one-shot request id, as `.foodLogged` uses
        /// it, and `revision` is 1.
        case planRequest              = "PLAN_REQUEST"
        /// Phone -> watch: the shopping list as the phone shows it, in
        /// `shoppingList`. `workoutID` is a fresh one-shot id and `revision`
        /// 1, as `.planRequest` uses them; the snapshot's own `generatedAt`
        /// says which of two is newer.
        case shoppingListPushed       = "SHOPPING_LIST_PUSHED"
        /// Watch -> phone: a line was ticked or unticked, in `shoppingTick`.
        /// One-shot id, revision 1.
        case shoppingTick             = "SHOPPING_TICK"
    }

    public enum Origin: String, Codable, CaseIterable, Sendable {
        case watchOS, wearOS, android, ios, pwa
    }

    public var event: Event
    public var workoutID: UUID
    public var revision: Int
    public var updatedAt: Date
    public var origin: Origin
    /// Present only when `event == .foodLogged`. `workoutID` is repurposed
    /// for a food-log event as a fresh, one-shot request ID (not an actual
    /// workout) — see `FoodLogPayload`'s own doc comment.
    public var foodLog: FoodLogPayload?
    /// Present only when `event == .planPushed`. Absent — never `null` — on
    /// every other event, so a build that predates plans never sees the key.
    public var plan: WorkoutPlan?
    /// Present only when `event == .sessionFinished`: the whole workout
    /// that was logged, so the receiver can store it without having watched
    /// the sets go by. Absent on a `SESSION_FINISHED` from a build that
    /// predates it, which reads exactly as it always did — a notification
    /// that a session ended, with nothing to store.
    public var session: FinishedSession?
    /// Present only when `event == .sessionFinished`, and only when heart
    /// rate was actually recorded. Absent is "not recorded", never zero.
    public var heartRate: SessionHeartRate?
    /// Present only when `event == .shoppingListPushed`.
    public var shoppingList: ShoppingListSnapshot?
    /// Present only when `event == .shoppingTick`.
    public var shoppingTick: ShoppingTick?

    private enum CodingKeys: String, CodingKey {
        case event
        case workoutID = "workoutId"
        case revision
        case updatedAt
        case origin
        case foodLog
        case plan
        case session
        case heartRate
        case shoppingList
        case shoppingTick
    }

    public init(event: Event, workoutID: UUID, revision: Int, updatedAt: Date,
                origin: Origin, foodLog: FoodLogPayload? = nil,
                plan: WorkoutPlan? = nil, session: FinishedSession? = nil,
                heartRate: SessionHeartRate? = nil,
                shoppingList: ShoppingListSnapshot? = nil,
                shoppingTick: ShoppingTick? = nil) {
        self.event = event
        self.workoutID = workoutID
        self.revision = revision
        self.updatedAt = updatedAt
        self.origin = origin
        self.foodLog = foodLog
        self.plan = plan
        self.session = session
        self.heartRate = heartRate
        self.shoppingList = shoppingList
        self.shoppingTick = shoppingTick
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        event = try container.decode(Event.self, forKey: .event)
        workoutID = try container.decode(UUID.self, forKey: .workoutID)
        revision = try container.decode(Int.self, forKey: .revision)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        origin = try container.decode(Origin.self, forKey: .origin)
        // decodeIfPresent treats both a missing key and an explicit JSON
        // `null` as nil, so either shape from another encoder decodes.
        foodLog = try container.decodeIfPresent(FoodLogPayload.self, forKey: .foodLog)
        plan = try container.decodeIfPresent(WorkoutPlan.self, forKey: .plan)
        session = try container.decodeIfPresent(FinishedSession.self, forKey: .session)
        heartRate = try container.decodeIfPresent(SessionHeartRate.self, forKey: .heartRate)
        shoppingList = try container.decodeIfPresent(ShoppingListSnapshot.self, forKey: .shoppingList)
        shoppingTick = try container.decodeIfPresent(ShoppingTick.self, forKey: .shoppingTick)

        // The schema says `revision` has a minimum of 1. Decoding is the only
        // place a foreign device's value enters, so reject it here rather than
        // letting a zero poison reconciliation later.
        guard revision >= 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .revision,
                in: container,
                debugDescription: "revision must be >= 1, got \(revision)"
            )
        }
    }
}

/// `event == .foodLogged`'s payload. `meal` is deliberately a plain string
/// (matching the schema, which does not constrain it to an enum) rather than
/// `FoodLogMeal`'s raw value being required here — `FoodLogMeal` (see
/// `FoodLogMeal.swift`) is this app's own convenience type for the picker UI;
/// callers pass `FoodLogMeal.rawValue` in.
public struct FoodLogPayload: Codable, Equatable, Sendable {
    public var foodRefID: String
    public var amountGrams: Double
    public var meal: String
    public var loggedAt: Date

    public init(foodRefID: String, amountGrams: Double, meal: String, loggedAt: Date) {
        self.foodRefID = foodRefID
        self.amountGrams = amountGrams
        self.meal = meal
        self.loggedAt = loggedAt
    }
}

extension SyncEnvelope {
    /// ISO-8601 with a `Z` offset, matching the schema's `date-time` format.
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Convenience for the payload dictionary WatchConnectivity actually sends.
    public func messageBody() throws -> [String: Any] {
        let data = try Self.encoder.encode(self)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncTransportError.malformedPayload
        }
        return object
    }

    public init(messageBody: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: messageBody)
        self = try Self.decoder.decode(SyncEnvelope.self, from: data)
    }
}

public enum SyncTransportError: Error {
    case malformedPayload
    case counterpartUnreachable
}
