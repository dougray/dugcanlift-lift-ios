import Foundation

/// The phone's calorie, macro and step goals, sent only while a goal is set.
/// "No goal" is not a zero goal: the key is simply absent.
public struct DayGoals: Codable, Equatable, Sendable {
    public var calories: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    public var steps: Double

    public init(calories: Double, protein: Double, carbs: Double, fat: Double, steps: Double) {
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.steps = steps
    }
}

/// What the phone's own food log adds up to for one local day, stamped with
/// the moment it was added up.
public struct DayTotals: Codable, Equatable, Sendable {
    public var calories: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    /// The phone's local day, `yyyy-MM-dd`.
    public var dayKey: String
    public var generatedAt: Date
    /// The `FOOD_LOGGED` ids of foods the watch logged that these totals already
    /// include. Optional: an older phone leaves it out and an older watch ignores
    /// it. It makes the totals complete on their own, so the watch never counts a
    /// food it logged twice when these arrive before the phone's acknowledgement.
    public var watchFoodIDs: [UUID]?

    public init(calories: Double, protein: Double, carbs: Double, fat: Double,
                dayKey: String, generatedAt: Date, watchFoodIDs: [UUID]? = nil) {
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.dayKey = dayKey
        self.generatedAt = generatedAt
        self.watchFoodIDs = watchFoodIDs
    }
}

/// `dayGoals` and `dayTotals`, extra keys beside the snapshot and the display
/// units in the same application-context dictionary. Optional on the wire, so an
/// older watch ignores them and an older phone leaves them out.
public enum DayFeedContext {
    public static let goalsKey = "dayGoals"
    public static let totalsKey = "dayTotals"

    /// Adds the keys that are present. Dates travel as ISO 8601, like every other date here.
    public static func adding(goals: DayGoals?, totals: DayTotals?,
                              to context: [String: Any]) throws -> [String: Any] {
        var context = context
        if let goals { context[goalsKey] = try object(goals) }
        if let totals { context[totalsKey] = try object(totals) }
        return context
    }

    /// Nil when the key is missing or its value is not a goal this build can read.
    public static func goals(in context: [String: Any]) -> DayGoals? {
        decode(DayGoals.self, from: context[goalsKey])
    }

    public static func totals(in context: [String: Any]) -> DayTotals? {
        decode(DayTotals.self, from: context[totalsKey])
    }

    /// A phone that pushes the day feed always sends totals, so their key is the sign.
    public static func isDayFeedPhone(_ context: [String: Any]) -> Bool {
        context[totalsKey] != nil
    }

    private static func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try SyncEnvelope.encoder.encode(value)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncTransportError.malformedPayload
        }
        return object
    }

    private static func decode<T: Decodable>(_ type: T.Type, from value: Any?) -> T? {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? SyncEnvelope.decoder.decode(type, from: data)
    }
}
