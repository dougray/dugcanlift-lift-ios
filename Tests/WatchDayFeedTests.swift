import XCTest
import SwiftData
import LiftCore
import LiftSync
@testable import Lift

@MainActor
final class WatchDayFeedTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "WatchDayFeedTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func entry(kcal: Double, protein: Double = 0, carbs: Double = 0, fat: Double = 0,
                       at date: Date) -> FoodEntry {
        FoodEntry(foodRefID: "usda:1", name: "Food", quantity: 100, servingUnit: "g", amountGrams: 100,
                  nutrition: NutritionFacts(calories: kcal, proteinG: protein, carbsG: carbs, fatG: fat,
                                            fiberG: 0, sugarG: 0, sodiumMg: 0),
                  mealType: .lunch, loggedAt: date)
    }

    func testGoalsAreNilUntilGoalIsSet() {
        let defaults = isolatedDefaults()
        defaults.set(2000.0, forKey: "goalCalories")
        XCTAssertNil(WatchDayFeed.goals(defaults: defaults))
        defaults.set(true, forKey: "goalIsSet")
        XCTAssertNotNil(WatchDayFeed.goals(defaults: defaults))
    }

    func testGoalsCarryTheFiveNumbers() {
        let defaults = isolatedDefaults()
        defaults.set(true, forKey: "goalIsSet")
        // Nothing else stored: the app's own defaults.
        XCTAssertEqual(WatchDayFeed.goals(defaults: defaults),
                       DayGoals(calories: 1748, protein: 160, carbs: 167, fat: 49, steps: 10_000))
        defaults.set(2300.0, forKey: "goalCalories")
        defaults.set(12_000.0, forKey: "goalSteps")
        XCTAssertEqual(WatchDayFeed.goals(defaults: defaults)?.calories, 2300)
        XCTAssertEqual(WatchDayFeed.goals(defaults: defaults)?.steps, 12_000)
    }

    func testTotalsSumTodaysEntriesOnly() throws {
        let context = makeContext()
        let now = Date.now
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: now))
        context.insert(entry(kcal: 300, protein: 20, carbs: 30, fat: 10, at: now))
        context.insert(entry(kcal: 200, protein: 5, carbs: 25, fat: 5, at: now))
        context.insert(entry(kcal: 999, at: yesterday))
        try context.save()

        let totals = WatchDayFeed.totals(in: context, today: DayKey.make(from: now), now: now)
        XCTAssertEqual(totals.calories, 500, accuracy: 0.001)
        XCTAssertEqual(totals.protein, 25, accuracy: 0.001)
        XCTAssertEqual(totals.carbs, 55, accuracy: 0.001)
        XCTAssertEqual(totals.fat, 15, accuracy: 0.001)
        XCTAssertEqual(totals.dayKey, DayKey.make(from: now))
        XCTAssertEqual(totals.generatedAt, now)
    }

    func testNeedsPushIgnoresGeneratedAt() {
        let defaults = isolatedDefaults()
        let a = DayTotals(calories: 1, protein: 1, carbs: 1, fat: 1, dayKey: "2026-12-29",
                          generatedAt: Date(timeIntervalSince1970: 0))
        var b = a
        b.generatedAt = Date(timeIntervalSince1970: 500)
        XCTAssertTrue(WatchDayFeed.needsPush(goals: nil, totals: a, defaults: defaults), "first time")
        XCTAssertFalse(WatchDayFeed.needsPush(goals: nil, totals: b, defaults: defaults), "only the stamp moved")
        b.calories = 2
        XCTAssertTrue(WatchDayFeed.needsPush(goals: nil, totals: b, defaults: defaults))
        let goals = DayGoals(calories: 1, protein: 1, carbs: 1, fat: 1, steps: 1)
        XCTAssertTrue(WatchDayFeed.needsPush(goals: goals, totals: b, defaults: defaults), "a goal appeared")
    }

    func testTotalsNameTheWatchFoodsTheyAlreadyCount() throws {
        let context = makeContext()
        let now = Date.now
        let ids = [UUID(), UUID()]
        let named = WatchDayFeed.totals(in: context, today: DayKey.make(from: now), now: now, watchFoodIDs: ids)
        XCTAssertEqual(named.watchFoodIDs, ids)
        let none = WatchDayFeed.totals(in: context, today: DayKey.make(from: now), now: now, watchFoodIDs: [])
        XCTAssertNil(none.watchFoodIDs, "no foods to name: the key is left out, as an older phone leaves it")
    }

    func testNamingAnotherFoodIsNewsToTheWatch() {
        let defaults = isolatedDefaults()
        let a = DayTotals(calories: 1, protein: 1, carbs: 1, fat: 1, dayKey: "2026-12-29",
                          generatedAt: Date(timeIntervalSince1970: 0))
        var b = a
        XCTAssertTrue(WatchDayFeed.needsPush(goals: nil, totals: a, defaults: defaults))
        b.watchFoodIDs = [UUID()]
        XCTAssertTrue(WatchDayFeed.needsPush(goals: nil, totals: b, defaults: defaults))
        XCTAssertFalse(WatchDayFeed.needsPush(goals: nil, totals: b, defaults: defaults))
    }

    func testReceiptsAreReadNewestLastAndCapped() {
        let defaults = isolatedDefaults()
        let ids = (0..<60).map { _ in UUID() }
        for id in ids { WatchFoodLogReceipts.record(id, in: defaults) }
        XCTAssertEqual(WatchFoodLogReceipts.recent(limit: 50, in: defaults), Array(ids.suffix(50)))
        XCTAssertEqual(WatchFoodLogReceipts.recent(in: isolatedDefaults("none")), [])
    }
}
