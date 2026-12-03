import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Lift

/// What LIFT iPhone hands Fill my week (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 19, and "Behavior to pin in tests" 1 and 4).
///
/// `Tests/Fixtures/fill-week-cases.json` is dugcanlift-kit's
/// `data/fill-week-cases.json`, copied byte for byte with its `.sha256`. Never
/// regenerate either from Swift, and never re-write the checksum by hand.
@MainActor
final class FillWeekInputTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "FillWeekInputTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    // MARK: - The kit's cases, through this app's wiring

    private struct Fixture: Decodable {
        let cases: [Case]

        struct Case: Decodable {
            let id: String
            let today: String
            let days: [String]
            let slots: [String]
            let goal: Figures?
            let chip: String?
            let recipes: [FixtureRecipe]
            let planned: [Planned]
            let expect: Expect
        }

        struct FixtureRecipe: Decodable {
            let id, name: String
            let perServing: Figures?
            let tags: [String]
        }

        struct Planned: Decodable {
            let day, slot, recipeId: String
            let figures: Figures?
        }

        struct Pick: Decodable, Equatable {
            let day, slot, recipeId: String
            let servings: Double
        }

        struct Expect: Decodable {
            let picks: [Pick]
            let summary: [String]
        }

        /// A number, or "NaN" / "Infinity" / "-Infinity", which JSON cannot hold.
        struct Figure: Decodable {
            let value: Double
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let d = try? c.decode(Double.self) { value = d; return }
                switch try c.decode(String.self) {
                case "NaN": value = .nan
                case "Infinity": value = .infinity
                case "-Infinity": value = -.infinity
                case let other:
                    throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a figure: \(other)")
                }
            }
        }

        struct Figures: Decodable {
            let calories, proteinG, carbsG, fatG: Figure
            var facts: NutritionFacts {
                NutritionFacts(calories: calories.value, proteinG: proteinG.value, carbsG: carbsG.value,
                               fatG: fatG.value)
            }
            var figures: PlanDayTotals.Figures {
                PlanDayTotals.Figures(calories: calories.value, proteinG: proteinG.value, carbsG: carbsG.value,
                                      fatG: fatG.value)
            }
        }
    }

    private func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "fill-week-cases", withExtension: "json"),
                                "Tests/Fixtures/fill-week-cases.json is the kit's fixture, copied verbatim")
        return try Data(contentsOf: url)
    }

    func testFillWeekFixtureChecksum() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "fill-week-cases", withExtension: "sha256"),
                                "fill-week-cases.sha256 is not in this build -- copy it from the kit beside the JSON")
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try fixtureData()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, "copy dugcanlift-kit/data/fill-week-cases.json AND .sha256 over together")
    }

    /// Every case as LIFT would meet it: real `Recipe`s in a store, tags in the
    /// side-car, planned meals as `PlannedMeal`s with their snapshot, then
    /// `FillWeekInput.request` and the kit's search and summary. The fixture's
    /// ids become UUIDs that sort in the same order, so a tie broken by id
    /// breaks the same way.
    func testFillCasesFromTheKitFixture() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: fixtureData())
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 24)
        for c in fixture.cases {
            let context = makeContext()
            let tagStore = RecipeTagStore(defaults: isolatedDefaults("fixture-\(c.id)"))

            let ids = Set(c.recipes.map(\.id) + c.planned.map(\.recipeId))
                .sorted { $0.lowercased().unicodeScalars.map(\.value).lexicographicallyPrecedes($1.lowercased().unicodeScalars.map(\.value)) }
            var uuid: [String: UUID] = [:]
            for (index, id) in ids.enumerated() {
                uuid[id] = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012X", index + 1))!
            }
            let back = Dictionary(uniqueKeysWithValues: uuid.map { ($0.value, $0.key) })

            let recipes = c.recipes.map { r -> Recipe in
                let recipe = Recipe(name: r.name, nutritionPerServing: r.perServing?.facts)
                recipe.id = uuid[r.id]!
                context.insert(recipe)
                tagStore.set(r.tags, for: recipe.id)
                return recipe
            }
            let planned = c.planned.map { p -> PlannedMeal in
                let stand = Recipe(name: p.recipeId, nutritionPerServing: p.figures?.facts)
                stand.id = uuid[p.recipeId]!
                let day = DayKey.date(from: p.day)!
                let meal = PlannedMeal(recipe: stand, mealType: MealType(rawValue: p.slot)!,
                                       plannedFor: Calendar.current.date(bySettingHour: 12, minute: 0, second: 0,
                                                                         of: day)!)
                XCTAssertEqual(meal.dayKey, p.day, c.id)
                context.insert(meal)
                return meal
            }
            try context.save()

            let request = FillWeekInput.request(today: c.today, days: c.days, slots: c.slots,
                                                goal: c.goal?.figures, chip: c.chip, recipes: recipes,
                                                tags: tagStore.all(), planned: planned)
            let result = FillWeek.suggest(request)
            let picks = result.picks.map {
                Fixture.Pick(day: $0.day, slot: $0.slot, recipeId: back[UUID(uuidString: $0.recipeID)!]!,
                             servings: $0.servings)
            }
            XCTAssertEqual(picks, c.expect.picks, c.id)
            XCTAssertEqual(FillWeek.summary(result), c.expect.summary, c.id)
        }
    }

    // MARK: - What goes in

    func testARecipeWithoutMacrosIsNeverPicked() throws {
        let context = makeContext()
        let none = Recipe(name: "Mystery stew")
        let zero = Recipe(name: "Blank bowl", nutritionPerServing: NutritionFacts(calories: 0, proteinG: 0,
                                                                                   carbsG: 0, fatG: 0))
        let real = Recipe(name: "Turkey chili", nutritionPerServing: NutritionFacts(calories: 600, proteinG: 45,
                                                                                    carbsG: 50, fatG: 20))
        [none, zero, real].forEach(context.insert)
        let days = (0..<7).map { DayKey.make(from: Calendar.current.date(byAdding: .day, value: $0, to: .now)!) }
        let request = FillWeekInput.request(today: days[0], days: days, slots: ["lunch", "dinner"],
                                            goal: .init(calories: 1800, proteinG: 150, carbsG: 180, fatG: 60),
                                            chip: nil, recipes: [none, zero, real], tags: [:], planned: [])
        let result = FillWeek.suggest(request)
        XCTAssertFalse(result.picks.isEmpty)
        XCTAssertTrue(result.picks.allSatisfy { $0.recipeID == FillWeekInput.searchID(real.id) })
        XCTAssertEqual(result.recipesWithoutMacros, 2)
        XCTAssertTrue(FillWeek.summary(result).contains("2 recipes have no macros, so they were not used."))
    }

    func testPlannedFiguresAreTheMealsOwnScaledSnapshot() {
        let context = makeContext()
        let recipe = Recipe(name: "Chili", servings: 4,
                            nutritionPerServing: NutritionFacts(calories: 500, proteinG: 40, carbsG: 50, fatG: 15))
        recipe.totalWeightGrams = 1000
        context.insert(recipe)
        let byServings = PlannedMeal(recipe: recipe, mealType: .lunch, plannedFor: .now, servings: 1.5)
        let byGrams = PlannedMeal(recipe: recipe, mealType: .dinner, plannedFor: .now, servings: 1, amountGrams: 125)
        // The recipe changes after it was planned: the snapshot is what counts.
        recipe.nutritionPerServing = NutritionFacts(calories: 900, proteinG: 1, carbsG: 1, fatG: 1)
        let request = FillWeekInput.request(today: DayKey.today, days: [DayKey.today], slots: [],
                                            goal: nil, chip: nil, recipes: [recipe], tags: [:],
                                            planned: [byServings, byGrams])
        XCTAssertEqual(request.planned.map(\.figures), [
            PlanDayTotals.Figures(calories: 750, proteinG: 60, carbsG: 75, fatG: 22.5),
            PlanDayTotals.Figures(calories: 250, proteinG: 20, carbsG: 25, fatG: 7.5)
        ])
        XCTAssertEqual(request.planned.map(\.slot), ["lunch", "dinner"])
        XCTAssertEqual(request.planned.map(\.recipeID), [FillWeekInput.searchID(recipe.id),
                                                         FillWeekInput.searchID(recipe.id)])
    }

    func testOnlyTheShownDaysMealsGoIn() {
        let context = makeContext()
        let recipe = Recipe(name: "Chili", nutritionPerServing: NutritionFacts(calories: 500, proteinG: 1,
                                                                               carbsG: 1, fatG: 1))
        context.insert(recipe)
        let lastWeek = PlannedMeal(recipe: recipe, mealType: .dinner,
                                   plannedFor: Calendar.current.date(byAdding: .day, value: -3, to: .now)!)
        let today = PlannedMeal(recipe: recipe, mealType: .dinner, plannedFor: .now)
        let request = FillWeekInput.request(today: DayKey.today, days: [DayKey.today], slots: ["dinner"],
                                            goal: nil, chip: nil, recipes: [recipe], tags: [:],
                                            planned: [lastWeek, today])
        XCTAssertEqual(request.planned.map(\.day), [DayKey.today])
    }

    func testFillRemembersSlotsOnTheDevice() {
        let defaults = isolatedDefaults()
        XCTAssertEqual(FillWeekInput.slots(in: defaults), ["breakfast", "lunch", "dinner"], "snack off to start")
        FillWeekInput.setSlots(["snack", "breakfast"], in: defaults)
        XCTAssertEqual(FillWeekInput.slots(in: defaults), ["breakfast", "snack"], "meal order")
        XCTAssertEqual(defaults.stringArray(forKey: "fillWeekSlots"), ["breakfast", "snack"])
        FillWeekInput.setSlots([], in: defaults)
        XCTAssertEqual(FillWeekInput.slots(in: defaults), [], "the last choice, even none")
        defaults.set(["brunch", "dinner", "DINNER"], forKey: "fillWeekSlots")
        XCTAssertEqual(FillWeekInput.slots(in: defaults), ["dinner"], "junk is dropped")
    }

    func testFillIsOffWithoutAGoalOrMacros() {
        let real = Recipe(name: "Chili", nutritionPerServing: NutritionFacts(calories: 500, proteinG: 1,
                                                                             carbsG: 1, fatG: 1))
        let bare = Recipe(name: "Stew")
        let goal = PlanDayTotals.Figures(calories: 1800, proteinG: 150, carbsG: 180, fatG: 60)
        XCTAssertNil(FillWeekInput.unavailable(goal: goal, recipes: [bare, real]))
        XCTAssertEqual(FillWeekInput.unavailable(goal: nil, recipes: [real]), .noGoal)
        XCTAssertEqual(FillWeekInput.unavailable(goal: .init(calories: 0, proteinG: 150, carbsG: 0, fatG: 0),
                                                 recipes: [real]), .noGoal)
        XCTAssertEqual(FillWeekInput.unavailable(goal: goal, recipes: [bare]), .noMacros)
        XCTAssertEqual(FillWeekInput.unavailable(goal: goal, recipes: []), .noMacros)
        XCTAssertEqual(FillWeekInput.Unavailable.noGoal.line, "Fill my week needs your goal. Set one first.")
        XCTAssertEqual(FillWeekInput.Unavailable.noMacros.line, "None of your recipes has macros yet.")
        // LIFT's own placeholder goal is never aimed at.
        XCTAssertNil(PlanDayLines.goal(isSet: false, calories: 1748, protein: 160, carbs: 167, fat: 49))
    }

    /// Nothing Fill says grades: no "best", "optimal", "perfect", "balanced",
    /// "match" or a percentage, in its own words or the kit's summary.
    func testFillWordsNeverGrade() throws {
        var strings = FillWeekWords.fixed + [FillWeekWords.add(1), FillWeekWords.add(18),
                                             FillWeekWords.servingsOf("Turkey chili"),
                                             FillWeekWords.changeLabel(day: "Tuesday", mealType: .dinner),
                                             FillWeekWords.removeLabel("Turkey chili"),
                                             FillWeekWords.alreadyPlanned("Overnight oats")]
        let fixture = try JSONDecoder().decode(Fixture.self, from: fixtureData())
        strings += fixture.cases.flatMap(\.expect.summary)
        for string in strings {
            for banned in ["best", "optimal", "perfect", "balanced", "match", "%"] {
                XCTAssertFalse(string.lowercased().contains(banned), "\(string) says \(banned)")
            }
        }
    }

    func testTheWords() {
        XCTAssertEqual(FillWeekWords.fillMyWeek, "Fill my week")
        XCTAssertEqual(FillWeekWords.intro, "Picks from your recipes to come close to your goal each day.")
        XCTAssertEqual(FillWeekWords.nothingUntilAdded, "Nothing is planned until you add it.")
        XCTAssertEqual(FillWeekWords.rules,
                       "Only empty meals are filled. A recipe is used at most once a day and twice a week.")
        XCTAssertEqual(FillWeekWords.mealTagRule,
                       "A recipe tagged breakfast, lunch, dinner or snack is used only for that meal.")
        XCTAssertEqual(FillWeekWords.add(18), "Add 18 meals to the plan")
        XCTAssertEqual(FillWeekWords.add(1), "Add 1 meal to the plan")
        XCTAssertEqual(FillWeekWords.servingsOf("Turkey chili"), "Servings of Turkey chili")
        XCTAssertEqual(FillWeekWords.changeLabel(day: "Tuesday", mealType: .dinner), "Change Tuesday dinner")
        XCTAssertEqual(FillWeekWords.removeLabel("Turkey chili"), "Remove Turkey chili from the suggestions")
        XCTAssertEqual(FillWeekWords.alreadyPlanned("Overnight oats"), "Already planned: Overnight oats")
        XCTAssertEqual(FillWeekWords.servingOptions, [0.5, 1, 1.5, 2, 3, 4])
    }

    /// `fillWeekSlots` is a device preference: a backup of a store that uses
    /// none of this is byte for byte what it was with the preference set.
    func testNothingNewInTheBackup() throws {
        let context = makeContext()
        let recipe = Recipe(name: "Chili", nutritionPerServing: NutritionFacts(calories: 500, proteinG: 1,
                                                                               carbsG: 1, fatG: 1))
        context.insert(recipe)
        context.insert(PlannedMeal(recipe: recipe, mealType: .dinner, plannedFor: .now))
        try context.save()
        let defaults = isolatedDefaults()
        let before = try BackupStore.build(context: context, defaults: defaults)
        FillWeekInput.setSlots(["snack"], in: defaults)
        let after = try BackupStore.build(context: context, defaults: defaults)
        XCTAssertEqual(try stripped(after), try stripped(before))
        XCTAssertFalse(String(decoding: after, as: UTF8.self).contains("fillWeekSlots"))
    }

    /// The file with its own save time taken out, which differs by the clock.
    private func stripped(_ data: Data) throws -> Data {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        root.removeValue(forKey: "saved")
        root.removeValue(forKey: "savedAt")
        root.removeValue(forKey: "exportedAt")
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }
}
