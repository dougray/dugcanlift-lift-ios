import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Lift

/// A planned day's totals in Cook → Plan (LIFT superproject
/// `docs/superpowers/specs/2026-11-30-plan-day-totals-design.md`, "Behavior to
/// pin in tests"). Item 4 is Coach's: LIFT has one person and one goal.
///
/// `Tests/Fixtures/plan-day-totals-cases.json` is dugcanlift-kit's
/// `data/plan-day-totals-cases.json`, copied byte for byte with its `.sha256`.
/// Never regenerate either from Swift, and never re-write the checksum by hand.
@MainActor
final class PlanDayTotalsTests: XCTestCase {

    // MARK: - The shared fixture (1)

    private struct Fixture: Decodable {
        let cases: [Case]
        struct Case: Decodable {
            let id: String
            let meals: [Meal?]
            let goal: Meal?
            let lines: [String]
        }
        struct Meal: Decodable {
            let calories: Double
            let proteinG: Double
            let carbsG: Double
            let fatG: Double
            var figures: PlanDayTotals.Figures {
                .init(calories: calories, proteinG: proteinG, carbsG: carbsG, fatG: fatG)
            }
        }
    }

    private func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "plan-day-totals-cases", withExtension: "json"),
                                "Tests/Fixtures/plan-day-totals-cases.json is the kit's fixture, copied verbatim")
        return try Data(contentsOf: url)
    }

    /// Hashes what the test bundle holds, as `DoughFixtureTests` does.
    func testPlanDayTotalsFixtureChecksum() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "plan-day-totals-cases", withExtension: "sha256"),
                                "plan-day-totals-cases.sha256 is not in this build -- copy it from the kit beside the JSON")
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try fixtureData()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            Tests/Fixtures/plan-day-totals-cases.json does not match plan-day-totals-cases.sha256.
            Copy dugcanlift-kit/data/plan-day-totals-cases.json AND .sha256 over together.
            """)
    }

    func testEveryFixtureCaseGivesItsExactLines() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: fixtureData())
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 10)
        for c in fixture.cases {
            XCTAssertEqual(PlanDayTotals.lines(meals: c.meals.map { $0?.figures }, goal: c.goal?.figures),
                           c.lines, c.id)
        }
    }

    // MARK: - Real planned meals

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private let today = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
    private var todayKey: String { DayKey.make(from: today) }

    private func recipe(_ name: String, _ perServing: NutritionFacts?, servings: Double = 4,
                        weighs grams: Double? = nil, in context: ModelContext) -> Recipe {
        let recipe = Recipe(name: name, servings: servings, nutritionPerServing: perServing)
        recipe.totalWeightGrams = grams
        context.insert(recipe)
        return recipe
    }

    @discardableResult
    private func plan(_ recipe: Recipe, _ type: MealType, servings: Double = 1, grams: Double? = nil,
                      on day: Date? = nil, in context: ModelContext) -> PlannedMeal {
        let meal = PlannedMeal(recipe: recipe, mealType: type, plannedFor: day ?? today,
                               servings: servings, amountGrams: grams)
        context.insert(meal)
        return meal
    }

    private func planned(_ context: ModelContext) throws -> [PlannedMeal] {
        try context.fetch(FetchDescriptor<PlannedMeal>(sortBy: [SortDescriptor(\.plannedFor)]))
    }

    private let oats = NutritionFacts(calories: 300, proteinG: 10, carbsG: 50, fatG: 6, fiberG: 8)
    private let chili = NutritionFacts(calories: 520, proteinG: 38, carbsG: 45, fatG: 18)

    // MARK: - (2) Never zero

    func testAMealWithoutNutritionIsNeverCountedAsZero() throws {
        let context = makeContext()
        plan(recipe("Oats", oats, in: context), .breakfast, in: context)
        plan(recipe("Chili", chili, in: context), .dinner, in: context)
        plan(recipe("Mystery stew", nil, in: context), .lunch, in: context)
        // The all-zero shape is "macros not set" here too, LIFT included.
        plan(recipe("Water", NutritionFacts(calories: 0, proteinG: 0, carbsG: 0, fatG: 0, fiberG: 3), in: context),
             .snack, in: context)
        try context.save()

        XCTAssertEqual(PlanDayLines.lines(try planned(context), dayKey: todayKey, goal: nil),
                       ["820 kcal · from 2 of 4 meals", "Protein 48 g · Carbs 95 g · Fat 24 g"])
    }

    func testFromNOfMAppearsOnlyWhenTheDayIsPartlyCovered() throws {
        let context = makeContext()
        plan(recipe("Oats", oats, in: context), .breakfast, in: context)
        plan(recipe("Chili", chili, in: context), .dinner, in: context)
        try context.save()
        let all = PlanDayLines.lines(try planned(context), dayKey: todayKey, goal: nil)
        XCTAssertEqual(all.count, 2)
        XCTAssertFalse(all[0].contains("from"), "\(all)")

        let none = makeContext()
        plan(recipe("Mystery stew", nil, in: none), .lunch, in: none)
        try none.save()
        XCTAssertEqual(PlanDayLines.lines(try planned(none), dayKey: todayKey, goal: nil), [],
                       "a day whose meals all lack nutrition shows nothing")
        XCTAssertEqual(PlanDayLines.lines([], dayKey: todayKey, goal: nil), [], "an empty day shows nothing")
    }

    func testOnlyThatDaysMealsCount() throws {
        let context = makeContext()
        plan(recipe("Oats", oats, in: context), .breakfast, in: context)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
        plan(recipe("Chili", chili, in: context), .dinner, on: tomorrow, in: context)
        try context.save()
        XCTAssertEqual(PlanDayLines.lines(try planned(context), dayKey: todayKey, goal: nil).first, "300 kcal")
        XCTAssertEqual(PlanDayLines.lines(try planned(context), dayKey: DayKey.make(from: tomorrow), goal: nil).first,
                       "520 kcal")
    }

    // MARK: - (3) No goal, and never a placeholder

    func testNoGoalShowsTotalsOnlyAndAPlaceholderIsNeverAGoal() throws {
        let context = makeContext()
        plan(recipe("Chili", chili, in: context), .dinner, in: context)
        try context.save()
        let meals = try planned(context)

        // MealPlanView's own defaults, which Home calls placeholders.
        let placeholder = PlanDayLines.goal(isSet: false, calories: 1748, protein: 160, carbs: 167, fat: 49)
        XCTAssertNil(placeholder)
        let lines = PlanDayLines.lines(meals, dayKey: todayKey, goal: placeholder)
        XCTAssertEqual(lines, ["520 kcal", "Protein 38 g · Carbs 45 g · Fat 18 g"])
        XCTAssertFalse(lines.joined().contains(" of "), "\(lines)")

        let saved = PlanDayLines.goal(isSet: true, calories: 2100, protein: 150, carbs: 220, fat: 70)
        XCTAssertEqual(PlanDayLines.lines(meals, dayKey: todayKey, goal: saved),
                       ["520 of 2100 kcal", "Protein 38 of 150 g · Carbs 45 of 220 g · Fat 18 of 70 g"])

        let zero = PlanDayLines.goal(isSet: true, calories: 0, protein: 150, carbs: 220, fat: 70)
        XCTAssertEqual(PlanDayLines.lines(meals, dayKey: todayKey, goal: zero).first, "520 kcal",
                       "a goal of 0 calories is no goal")
    }

    // MARK: - (5) Each meal's figure is what logging it writes

    func testEachMealContributesItsOwnScaledSnapshotUnrounded() throws {
        let context = makeContext()
        let odd = NutritionFacts(calories: 333.3, proteinG: 21.7, carbsG: 30.05, fatG: 9.45)
        let bowl = recipe("Bowl", odd, servings: 3, in: context)
        let byServing = plan(bowl, .lunch, servings: 1.5, in: context)
        let weighed = recipe("Lasagne", chili, servings: 6, weighs: 1800, in: context)
        let byGrams = plan(weighed, .dinner, grams: 275, in: context)
        try context.save()

        for meal in [byServing, byGrams] {
            let input = try XCTUnwrap(PlanDayLines.figures(of: meal))
            let source = try XCTUnwrap(meal.scaledNutrition)
            XCTAssertEqual(input, PlanDayTotals.Figures(calories: source.calories, proteinG: source.proteinG,
                                                       carbsG: source.carbsG, fatG: source.fatG), meal.recipeName)
            let logged = try XCTUnwrap(meal.makeFoodEntry()).nutrition
            XCTAssertEqual(input.calories, logged.calories, meal.recipeName)
            XCTAssertEqual(input.proteinG, logged.proteinG, meal.recipeName)
            XCTAssertEqual(input.carbsG, logged.carbsG, meal.recipeName)
            XCTAssertEqual(input.fatG, logged.fatG, meal.recipeName)
        }

        XCTAssertEqual(PlanDayLines.figures(of: byServing)?.calories ?? 0, 333.3 * 1.5, accuracy: 1e-9,
                       "servings scale the per-serving snapshot")
        XCTAssertEqual(PlanDayLines.figures(of: byGrams)?.calories ?? 0, 520 * 6 / 1800 * 275, accuracy: 1e-9,
                       "grams scale the per-gram snapshot, not the servings")

        // The day sums unrounded and rounds once: 499.95 + 476.67 = 976.62.
        let lines = PlanDayLines.lines(try planned(context), dayKey: todayKey, goal: nil)
        XCTAssertEqual(lines.first, "977 kcal")
    }

    func testTheSnapshotWinsOverTheRecipeEditedSince() throws {
        let context = makeContext()
        let chiliRecipe = recipe("Chili", chili, in: context)
        plan(chiliRecipe, .dinner, in: context)
        try context.save()
        chiliRecipe.nutritionPerServing = NutritionFacts(calories: 900, proteinG: 1, carbsG: 1, fatG: 1)
        try context.save()
        XCTAssertEqual(PlanDayLines.lines(try planned(context), dayKey: todayKey, goal: nil).first, "520 kcal",
                       "LIFT reads the meal's own snapshot, what logging it would write")
    }

    // MARK: - (6) Nothing sent or stored changes

    func testTheLinkIsByteIdenticalAndNothingIsStored() throws {
        let context = makeContext()
        plan(recipe("Oats", oats, in: context), .breakfast, in: context)
        plan(recipe("Chili", chili, in: context), .dinner, in: context)
        context.insert(FoodEntry(foodRefID: "manual", name: "Toast", quantity: 1, servingUnit: "serving",
                                 nutrition: NutritionFacts(calories: 90, proteinG: 3, carbsG: 15, fatG: 1),
                                 mealType: .breakfast))
        try context.save()

        // The link is stamped with the second it was made in (`z`) and the day
        // (`t`); built twice from one clock reading, two links of the same data
        // are the same link, however long the test takes between them.
        let madeAt = Date.now
        func link() throws -> String {
            let snapshot = CoachShare.Snapshot(
                days: try context.fetch(FetchDescriptor<WorkoutDay>()),
                food: try context.fetch(FetchDescriptor<FoodEntry>()),
                measurements: try context.fetch(FetchDescriptor<BodyMeasurement>()),
                outdoor: try context.fetch(FetchDescriptor<OutdoorActivity>()),
                goal: nil, unit: .pounds)
            return try CoachShare.buildLink(from: snapshot, weeks: 2, itemised: true, lastRoute: false,
                                            now: madeAt)
        }
        let before = try link()
        let defaultsBefore = Set(UserDefaults.standard.dictionaryRepresentation().keys)
        let foodBefore = try context.fetchCount(FetchDescriptor<FoodEntry>())

        let goal = PlanDayLines.goal(isSet: true, calories: 2000, protein: 150, carbs: 200, fat: 60)
        XCTAssertEqual(PlanDayLines.lines(try planned(context), dayKey: todayKey, goal: goal).count, 2)

        XCTAssertFalse(context.hasChanges, "reading a day's totals writes nothing to the store")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodEntry>()), foodBefore)
        XCTAssertEqual(Set(UserDefaults.standard.dictionaryRepresentation().keys), defaultsBefore)
        XCTAssertEqual(try link(), before)
    }
}
