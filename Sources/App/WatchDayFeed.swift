import Foundation
import SwiftData
import CryptoKit
import LiftCore
import LiftSync

/// What the phone tells the watch about the day: its goals, and what its own
/// food log adds up to. Both ride in the application context the phone
/// already pushes (`WatchSyncReceiver.pushRecentFoodsSnapshot`), beside the
/// recent foods and the display units.
///
/// A pure mapping with no `WCSession` in it, so it can be tested. Only the
/// fetch is main-actor: the goals and the hash read nothing but defaults.
enum WatchDayFeed {

    /// Where the last pushed day's hash is kept, so a save that changes
    /// nothing the watch shows sends nothing.
    static let hashKey = "watchDayFeedHash"

    /// The goals the person saved. **Nil until `goalIsSet`**: the placeholder
    /// numbers a fresh install shows are not a goal, and "no goal" is not a
    /// zero goal, so the key is left out of the context altogether.
    static func goals(defaults: UserDefaults) -> DayGoals? {
        guard defaults.bool(forKey: "goalIsSet") else { return nil }
        func value(_ key: String, _ fallback: Double) -> Double {
            (defaults.object(forKey: key) as? Double) ?? fallback
        }
        return DayGoals(calories: value("goalCalories", 1748), protein: value("goalProtein", 160),
                        carbs: value("goalCarbs", 167), fat: value("goalFat", 49),
                        steps: value("goalSteps", 10_000))
    }

    /// Today's food as Home adds it up, stamped `now`. Summed unrounded: the
    /// watch truncates, as Home does. `watchFoodIDs` names the watch-logged
    /// foods this phone has stored, which these totals therefore include; empty
    /// leaves the key out.
    @MainActor
    static func totals(in context: ModelContext, today: String = DayKey.today,
                       now: Date = .now, watchFoodIDs: [UUID] = []) -> DayTotals {
        let entries = (try? context.fetch(FetchDescriptor<FoodEntry>(
            predicate: #Predicate { $0.dayKey == today }))) ?? []
        let sum = entries.totalNutrition
        return DayTotals(calories: sum.calories, protein: sum.proteinG, carbs: sum.carbsG,
                         fat: sum.fatG, dayKey: today, generatedAt: now,
                         watchFoodIDs: watchFoodIDs.isEmpty ? nil : watchFoodIDs)
    }

    /// Whether this day differs from the last one pushed, recording it when it
    /// does. The hash is of everything but `generatedAt`: a new time stamp on
    /// the same day is not news.
    static func needsPush(goals: DayGoals?, totals: DayTotals, defaults: UserDefaults) -> Bool {
        let hash = contentHash(goals: goals, totals: totals)
        guard defaults.string(forKey: hashKey) != hash else { return false }
        defaults.set(hash, forKey: hashKey)
        return true
    }

    private struct Hashed: Encodable {
        var goals: DayGoals?
        var calories, protein, carbs, fat: Double
        var dayKey: String
        var watchFoodIDs: [UUID]?
    }

    private static func contentHash(goals: DayGoals?, totals: DayTotals) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(Hashed(goals: goals, calories: totals.calories,
                                               protein: totals.protein, carbs: totals.carbs,
                                               fat: totals.fat, dayKey: totals.dayKey,
                                               watchFoodIDs: totals.watchFoodIDs))) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
