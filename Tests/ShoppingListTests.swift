import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Lift

/// The shopping list you can write on (Phase B of the LIFT superproject's
/// `docs/superpowers/plans/2026-11-29-dough-and-shopping-list.md`): added
/// lines, notes, Clear ticks, Add ingredients, Scan and the Share/Print text.
/// Every write goes through `ShoppingListEdits`, the screen's own path.
@MainActor
final class ShoppingListTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    @discardableResult
    private func recipe(_ name: String, servings: Double, lines: [String],
                        in context: ModelContext) -> Recipe {
        let recipe = Recipe(name: name, servings: servings)
        context.insert(recipe)
        for (index, line) in lines.enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: index)
            ingredient.recipe = recipe
            context.insert(ingredient)
        }
        try? context.save()
        return recipe
    }

    @discardableResult
    private func plan(_ recipe: Recipe, servings: Double, in context: ModelContext) -> PlannedMeal {
        let meal = PlannedMeal(recipe: recipe, mealType: .dinner, plannedFor: .now, servings: servings)
        context.insert(meal)
        try? context.save()
        return meal
    }

    private func items(in context: ModelContext) -> [AddedShoppingItem] {
        (try? context.fetch(FetchDescriptor<AddedShoppingItem>())) ?? []
    }

    // MARK: - Added lines

    func testAddedItemSurvivesPlanChange() throws {
        let context = makeContext()
        let salad = recipe("Salad", servings: 2, lines: ["300 g spinach"], in: context)
        let meal = plan(salad, servings: 2, in: context)
        ShoppingListEdits.add("Birthday candles", in: context)
        XCTAssertEqual(ShoppingListEdits.rows(in: context).map(\.name), ["Birthday candles", "spinach"])

        context.delete(meal)
        try context.save()
        XCTAssertEqual(ShoppingListEdits.rows(in: context).map(\.name), ["Birthday candles"],
                       "the plan's line went with the meal; the added one stays")

        plan(salad, servings: 4, in: context)
        XCTAssertEqual(ShoppingListEdits.rows(in: context).map(\.name), ["Birthday candles", "spinach"])
        XCTAssertEqual(items(in: context).map(\.text), ["Birthday candles"])
    }

    func testAnEmptyFieldAddsNothingAndTextIsTrimmed() {
        let context = makeContext()
        XCTAssertNil(ShoppingListEdits.add("", in: context))
        XCTAssertNil(ShoppingListEdits.add("   \n", in: context))
        XCTAssertTrue(items(in: context).isEmpty)
        ShoppingListEdits.add("  2 lb chicken ", in: context)
        XCTAssertEqual(items(in: context).map(\.text), ["2 lb chicken"],
                       "the text is the line; nothing parses it as an amount")
        XCTAssertEqual(ShoppingListEdits.rows(in: context).first?.amounts, [:])
    }

    func testDerivedAndAddedLinesShareOneOrder() {
        let spinachKey = "spinach"
        let derived = [
            ShoppingListLine(key: spinachKey, displayName: "Spinach", amounts: ["g": 300], unparsed: []),
            ShoppingListLine(key: "apples", displayName: "apples", amounts: ["\u{0000}count": 3], unparsed: [])
        ]
        let early = Date(timeIntervalSince1970: 1_000)
        let late = Date(timeIntervalSince1970: 2_000)
        let a = UUID(), b = UUID(), c = UUID()
        let added = [
            ShoppingRows.Added(id: a, text: "spinach", note: nil, addedAt: late),
            ShoppingRows.Added(id: b, text: "Bread", note: nil, addedAt: early),
            ShoppingRows.Added(id: c, text: "SPINACH", note: nil, addedAt: early)
        ]
        let rows = ShoppingRows.rows(derived: derived, added: added, ticks: [], notes: [:])
        XCTAssertEqual(rows.map(\.name), ["apples", "Bread", "Spinach", "SPINACH", "spinach"])
        XCTAssertEqual(rows.map(\.addedID), [nil, b, nil, c, a],
                       "on equal names the derived line is first, then added lines by when they were added")
    }

    func testAnAddedLinesTickKeyIsItsIdInLowerCase() {
        let id = try! XCTUnwrap(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        XCTAssertEqual(ShoppingRows.tickKey(forAdded: id), "added:6f9619ff-8b86-d011-b42d-00c04fc964ff")
    }

    func testTickingAddedItemDoesNotTickDerivedLineOfSameName() throws {
        let context = makeContext()
        plan(recipe("Salad", servings: 1, lines: ["300 g spinach"], in: context), servings: 1, in: context)
        let mine = try XCTUnwrap(ShoppingListEdits.add("spinach", in: context))

        ShoppingListEdits.toggle(ShoppingRows.tickKey(forAdded: mine.id), in: context)
        var rows = ShoppingListEdits.rows(in: context)
        XCTAssertEqual(rows.map(\.checked), [false, true], "only the added line is ticked")
        XCTAssertNil(rows.first?.addedID, "the derived line sorts first on an equal name")

        ShoppingListEdits.toggle(ShoppingRows.tickKey(forAdded: mine.id), in: context)
        ShoppingListEdits.toggle("spinach", in: context)
        rows = ShoppingListEdits.rows(in: context)
        XCTAssertEqual(rows.map(\.checked), [true, false], "and the derived line ticks alone")
    }

    func testRemovingAnAddedLineTakesItsTickAndLeavesTheRest() throws {
        let context = makeContext()
        let gone = try XCTUnwrap(ShoppingListEdits.add("Eggs", in: context))
        ShoppingListEdits.add("Milk", in: context)
        ShoppingListEdits.toggle(ShoppingRows.tickKey(forAdded: gone.id), in: context)
        ShoppingListEdits.remove([gone.id], in: context)
        XCTAssertEqual(items(in: context).map(\.text), ["Milk"])
        XCTAssertTrue(try context.fetch(FetchDescriptor<ShoppingListCheck>()).isEmpty)
    }

    // MARK: - Notes

    func testNoteOnDerivedLineHiddenNotDeletedWhenPlanDropsIt() throws {
        let context = makeContext()
        let salad = recipe("Salad", servings: 2, lines: ["300 g spinach", "2 lemons"], in: context)
        let meal = plan(salad, servings: 2, in: context)
        let spinach = try XCTUnwrap(ShoppingListEdits.rows(in: context).first { $0.name == "spinach" })
        ShoppingListEdits.setNote("  baby leaves ", on: spinach, in: context)
        XCTAssertEqual(ShoppingListEdits.rows(in: context).first { $0.name == "spinach" }?.note, "baby leaves")

        // A plan change that keeps the line keeps the note on it.
        meal.servings = 4
        try context.save()
        XCTAssertEqual(ShoppingListEdits.rows(in: context).first { $0.name == "spinach" }?.note, "baby leaves")

        context.delete(meal)
        try context.save()
        XCTAssertTrue(ShoppingListEdits.rows(in: context).isEmpty, "not shown")
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingNote>()).map(\.text), ["baby leaves"],
                       "and not deleted")

        plan(salad, servings: 1, in: context)
        XCTAssertEqual(ShoppingListEdits.rows(in: context).first { $0.name == "spinach" }?.note, "baby leaves",
                       "it comes back with the line")
    }

    func testAnEmptyNoteRemovesItOnEitherKindOfLine() throws {
        let context = makeContext()
        plan(recipe("Salad", servings: 1, lines: ["300 g spinach"], in: context), servings: 1, in: context)
        ShoppingListEdits.add("Bread", in: context)
        for row in ShoppingListEdits.rows(in: context) {
            ShoppingListEdits.setNote("ripe ones", on: row, in: context)
        }
        XCTAssertEqual(ShoppingListEdits.rows(in: context).map(\.note), ["ripe ones", "ripe ones"])
        XCTAssertEqual(items(in: context).first?.note, "ripe ones", "an added line's note is on the item")

        for row in ShoppingListEdits.rows(in: context) {
            ShoppingListEdits.setNote("  ", on: row, in: context)
        }
        XCTAssertEqual(ShoppingListEdits.rows(in: context).map(\.note), [nil, nil])
        XCTAssertTrue(try context.fetch(FetchDescriptor<ShoppingNote>()).isEmpty)
        XCTAssertNil(items(in: context).first?.note, "nil, never an empty string")
    }

    // MARK: - Clear ticks

    func testClearTicksDeletesOnlyTickedAddedItems() throws {
        let context = makeContext()
        plan(recipe("Salad", servings: 1, lines: ["300 g spinach"], in: context), servings: 1, in: context)
        let bought = try XCTUnwrap(ShoppingListEdits.add("Candles", in: context))
        ShoppingListEdits.add("Bread", in: context)
        ShoppingListEdits.toggle(ShoppingRows.tickKey(forAdded: bought.id), in: context)
        ShoppingListEdits.toggle("spinach", in: context)

        XCTAssertEqual(ShoppingListEdits.clearTicks(in: context), 1)

        XCTAssertEqual(items(in: context).map(\.text), ["Bread"], "the unticked added line stays")
        let rows = ShoppingListEdits.rows(in: context)
        XCTAssertEqual(rows.map(\.name), ["Bread", "spinach"], "a derived line is unticked, never deleted")
        XCTAssertFalse(rows.contains(where: \.checked))
        XCTAssertTrue(try context.fetch(FetchDescriptor<ShoppingListCheck>()).isEmpty)
    }

    func testTheClearTicksRuleOnValues() {
        let ticked = UUID(), unticked = UUID()
        let added = [ShoppingRows.Added(id: ticked, text: "a", note: nil, addedAt: .now),
                     ShoppingRows.Added(id: unticked, text: "b", note: nil, addedAt: .now)]
        XCTAssertEqual(ShoppingRows.idsClearedByClearTicks(
            added: added, ticks: [ShoppingRows.tickKey(forAdded: ticked), "b"]), [ticked],
            "a derived tick named like an added line deletes nothing")
    }

    /// The store cuts the count sentinel at its NUL, so a count read back
    /// from it has the unit "". It is still a count: printed bare, with no
    /// trailing space, on the screen, in the text and in an added line. Since
    /// LiftKit 1.20.0 the kit reads "" as the count itself
    /// (`IngredientParser.isCount`); this app has no repair of its own.
    func testACountReadBackFromTheStoreIsStillACount() throws {
        let container = LiftStore.makeContainer(inMemory: true)
        let writer = ModelContext(container)
        let salad = recipe("Salad", servings: 1, lines: ["2 lemons"], in: writer)
        plan(salad, servings: 1, in: writer)

        let reader = ModelContext(container)
        let stored = try XCTUnwrap(reader.fetch(FetchDescriptor<RecipeIngredient>()).first)
        XCTAssertNotEqual(stored.unit, IngredientParser.countUnit,
                          "the store cuts the NUL: this test is what pins the kit reading \"\" as a count")
        let row = try XCTUnwrap(ShoppingListEdits.rows(in: reader).first)
        XCTAssertEqual(row.amounts, [IngredientParser.countUnit: 1 * 2])
        XCTAssertEqual(ShoppingRows.text([row]), "Shopping list\n[ ] lemons, 2")
        let fresh = try XCTUnwrap(reader.fetch(FetchDescriptor<Recipe>()).first)
        XCTAssertEqual(ShoppingRows.ingredientTexts(for: fresh, servings: 1), ["lemons, 2"])
    }

    // MARK: - Add ingredients

    func testAddIngredientsMatchesPlanListAtSameServings() throws {
        let lines = ["600 g chicken thigh", "2 tbsp olive oil", "olive oil", "3 lemons",
                     "1 pinch of saffron", "1 clove garlic", "salt to taste"]

        let planned = makeContext()
        let plannedRecipe = recipe("Chicken", servings: 4, lines: lines, in: planned)
        let meal = plan(plannedRecipe, servings: 2, in: planned)
        // The recipe was saved, so its count comes back from the store as
        // "", which the kit reads as the count.
        let fromPlan = ShoppingList.build(from: [meal], recipes: [plannedRecipe.id: plannedRecipe])
            .map(ShoppingList.addedItemText)

        let added = makeContext()
        let addedRecipe = recipe("Chicken", servings: 4, lines: lines, in: added)
        ShoppingListEdits.addIngredients(of: addedRecipe, servings: 2, in: added)

        XCTAssertEqual(items(in: added).map(\.text).sorted(), fromPlan.sorted())
        XCTAssertTrue(fromPlan.contains("chicken thigh, 300 g"), "\(fromPlan)")
        // A bare "olive oil" repeats the line's name, so it reads once.
        XCTAssertTrue(fromPlan.contains("olive oil, 1 tbsp"), "\(fromPlan)")
        XCTAssertTrue(try added.fetch(FetchDescriptor<PlannedMeal>()).isEmpty, "no meal is booked")

        // The two lists, printed, say the same amounts for every line that has one.
        let planText = ShoppingRows.text(ShoppingListEdits.rows(in: planned).filter { !$0.amounts.isEmpty })
        for row in ShoppingListEdits.rows(in: planned) where !row.amounts.isEmpty {
            let addedLine = ShoppingList.addedItemText(ShoppingListLine(
                key: row.tickKey, displayName: row.name, amounts: row.amounts, unparsed: row.unparsed))
            XCTAssertTrue(planText.contains("] \(addedLine)"), "\(addedLine) in \(planText)")
        }
    }

    func testAddingARecipeTwiceAddsItsLinesTwice() {
        let context = makeContext()
        let toast = recipe("Toast", servings: 1, lines: ["2 slices bread"], in: context)
        ShoppingListEdits.addIngredients(of: toast, servings: 1, in: context)
        ShoppingListEdits.addIngredients(of: toast, servings: 1, in: context)
        XCTAssertEqual(items(in: context).count, 2, "duplicates are not merged")
    }

    func testTheStepperStartsAtTheRecipesServingsAndNeverGoesUnderAHalf() {
        XCTAssertEqual(AddIngredientsView.startingServings(for: Recipe(name: "Stew", servings: 6)), 6)
        XCTAssertEqual(AddIngredientsView.startingServings(for: Recipe(name: "Bite", servings: 0.25)), 0.5)
        XCTAssertEqual(AddIngredientsView.step, 0.5)
        XCTAssertEqual(AddIngredientsView.minimum, 0.5)
    }

    func testTheConfirmationWords() {
        XCTAssertEqual(ShoppingWords.added(1), "Added 1 item to the list")
        XCTAssertEqual(ShoppingWords.added(7), "Added 7 items to the list")
        XCTAssertEqual(ShoppingWords.clearTicksFootnote, "Ticked items you added are removed.")
        XCTAssertEqual(ShoppingWords.addIngredients, "Add ingredients to the list")
        XCTAssertEqual(ShoppingWords.scanMiss, "Not in the offline food list. Type it instead.")
    }

    // MARK: - Scan

    func testScanMissAddsNothing() {
        let context = makeContext()
        let miss = BarcodeLookup.look(up: "036000291452", symbology: nil, in: context)
        XCTAssertEqual(ShoppingListEdits.addScanned(miss, in: context), .miss)
        let unclean = BarcodeLookup.look(up: "036000291453", symbology: nil, in: context)
        XCTAssertEqual(ShoppingListEdits.addScanned(unclean, in: context), .didNotScanCleanly)
        XCTAssertTrue(items(in: context).isEmpty)
    }

    func testAScannedProductIsItsNameAndBrand() {
        let context = makeContext()
        let flakes = NutritionFacts(calories: 357, proteinG: 7, carbsG: 84, fatG: 0.4)
        let food = RememberedFoods.remember(code: "36000291452", name: "Corn flakes", per100g: flakes, in: context)
        food.brand = "Kellogg's"
        let hit = BarcodeLookup.look(up: "036000291452", symbology: nil, in: context)
        XCTAssertEqual(ShoppingListEdits.addScanned(hit, in: context), .add("Corn flakes, Kellogg's"))
        XCTAssertEqual(items(in: context).map(\.text), ["Corn flakes, Kellogg's"])
        XCTAssertEqual(ShoppingScan.itemText(name: "Oats", brand: nil), "Oats")
        XCTAssertEqual(ShoppingScan.itemText(name: "Oats", brand: "  "), "Oats")
    }

    // MARK: - Nothing reaches a coach

    /// LIFT sends no plan link; what leaves this phone for a coach is the
    /// Send to Coach link, and it must not move by a byte for anything on the
    /// shopping list.
    func testPlanLinkByteIdenticalWithNotesAndItems() throws {
        let context = makeContext()
        let salad = recipe("Salad", servings: 2, lines: ["300 g spinach"], in: context)
        let meal = plan(salad, servings: 2, in: context)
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

        let mine = try XCTUnwrap(ShoppingListEdits.add("Birthday candles", in: context))
        ShoppingListEdits.addIngredients(of: salad, servings: 3, in: context)
        for row in ShoppingListEdits.rows(in: context) {
            ShoppingListEdits.setNote("a note", on: row, in: context)
        }
        ShoppingListEdits.toggle(ShoppingRows.tickKey(forAdded: mine.id), in: context)

        XCTAssertEqual(try link(), before)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlannedMeal>()).map(\.id), [meal.id],
                       "the plan is untouched")
    }

    // MARK: - Share and Print text

    private struct TextFixture: Decodable {
        let cases: [Case]
        struct Case: Decodable {
            let id: String
            let grouped: Bool
            let sections: [Section]
            let text: String
        }
        struct Section: Decodable {
            let aisle: String?
            let lines: [Line]
        }
        struct Line: Decodable {
            let name: String
            let amounts: [String: Double]
            let unparsed: [String]
            let checked: Bool
            let note: String?
        }
    }

    private func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "shopping-text-cases", withExtension: "json"),
                                "Tests/Fixtures/shopping-text-cases.json is the kit's fixture, copied verbatim")
        return try Data(contentsOf: url)
    }

    /// Hashes what the test bundle holds, as `DoughFixtureTests` does.
    func testShoppingTextFixtureChecksum() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "shopping-text-cases", withExtension: "sha256"),
                                "shopping-text-cases.sha256 is not in this build -- copy it from the kit beside the JSON")
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try fixtureData()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            Tests/Fixtures/shopping-text-cases.json does not match shopping-text-cases.sha256.
            Copy dugcanlift-kit/data/shopping-text-cases.json AND .sha256 over together.
            """)
    }

    /// Every case through the kit, and every ungrouped case through the
    /// screen's own path, `ShoppingRows.text`, which is what Share and Print
    /// send while there are no aisles.
    func testShoppingTextMatchesFixture() throws {
        let fixture = try JSONDecoder().decode(TextFixture.self, from: fixtureData())
        XCTAssertFalse(fixture.cases.isEmpty)
        var ungrouped = 0
        for c in fixture.cases {
            let sections = c.sections.map { section in
                ShoppingListText.Section(aisle: section.aisle, lines: section.lines.map {
                    ShoppingListText.Line(name: $0.name, amounts: $0.amounts, unparsed: $0.unparsed,
                                          checked: $0.checked, note: $0.note)
                })
            }
            XCTAssertEqual(ShoppingListText.text(sections, grouped: c.grouped), c.text, c.id)
            guard !c.grouped else { continue }
            ungrouped += 1
            let rows = c.sections.flatMap(\.lines).map { line in
                ShoppingRow(source: .derived(key: line.name.lowercased()), name: line.name, amounts: line.amounts,
                            unparsed: line.unparsed, note: line.note, checked: line.checked,
                            tickKey: line.name.lowercased())
            }
            XCTAssertEqual(ShoppingRows.text(rows), c.text, c.id)
        }
        XCTAssertGreaterThan(ungrouped, 0)
    }

    /// The text is the screen: the same rows, in the same order, with the
    /// added lines, ticks and notes on them.
    func testTheSharedTextIsTheScreensRowsInTheScreensOrder() throws {
        let context = makeContext()
        plan(recipe("Salad", servings: 1, lines: ["300 g spinach", "2 lemons"], in: context), servings: 1, in: context)
        let candles = try XCTUnwrap(ShoppingListEdits.add("Birthday candles", in: context))
        ShoppingListEdits.toggle(ShoppingRows.tickKey(forAdded: candles.id), in: context)
        let lemons = try XCTUnwrap(ShoppingListEdits.rows(in: context).first { $0.name == "lemons" })
        ShoppingListEdits.setNote("unwaxed", on: lemons, in: context)

        XCTAssertEqual(ShoppingRows.text(ShoppingListEdits.rows(in: context)), """
            Shopping list
            [x] Birthday candles
            [ ] lemons, 2
                note: unwaxed
            [ ] spinach, 300 g
            """)
    }
}
