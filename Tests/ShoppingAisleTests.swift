import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// The shopping list by aisle (LIFT superproject,
/// `docs/superpowers/plans/2026-11-30-recime-features.md`, "Phase B deltas"):
/// derived and added lines under the kit's ten headings, the list's own order
/// inside each, and nothing about a tick, an amount or a note changed by it.
/// The matcher itself is the kit's, tested there against `aisles-cases.json`.
@MainActor
final class ShoppingAisleTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    @discardableResult
    private func plan(_ name: String, lines: [String], in context: ModelContext) -> Recipe {
        let recipe = Recipe(name: name, servings: 1)
        context.insert(recipe)
        for (index, line) in lines.enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: index)
            ingredient.recipe = recipe
            context.insert(ingredient)
        }
        context.insert(PlannedMeal(recipe: recipe, mealType: .dinner, plannedFor: .now, servings: 1))
        try? context.save()
        return recipe
    }

    func testTheHeadingsInOrder() {
        XCTAssertEqual(ShoppingAisle.allCases.map(\.title), [
            "Produce", "Meat & seafood", "Dairy & eggs", "Bakery", "Frozen", "Canned & jarred",
            "Pantry", "Spices", "Drinks", "Other"
        ])
        XCTAssertEqual(ShoppingWords.groupByAisle, "Group by aisle")
    }

    func testAddedAndDerivedOfOneNameShareAnAisle() throws {
        let context = makeContext()
        plan("Thighs", lines: ["600 g chicken thigh"], in: context)
        let added = try XCTUnwrap(ShoppingListEdits.add("Chicken thigh, 600 g", in: context))

        let rows = ShoppingListEdits.rows(in: context)
        XCTAssertEqual(rows.map(\.aisle), [.meat, .meat])
        let meat = try XCTUnwrap(ShoppingRows.grouped(rows).first { $0.aisle == .meat })
        XCTAssertEqual(meat.rows.map(\.tickKey), ["chicken thigh", ShoppingRows.tickKey(forAdded: added.id)],
                       "adjacent, the plan's line first")

        ShoppingListEdits.toggle(ShoppingRows.tickKey(forAdded: added.id), in: context)
        XCTAssertEqual(ShoppingListEdits.rows(in: context).map(\.checked), [false, true],
                       "the two ticks stay apart")
    }

    func testACanUnitIsCanned() throws {
        let context = makeContext()
        plan("Sauce", lines: ["1 can (14 oz) tomatoes", "2 tomatoes"], in: context)
        let rows = ShoppingListEdits.rows(in: context)
        XCTAssertEqual(rows.first { $0.name == "(14 oz) tomatoes" }?.aisle, .canned,
                       "the can decides, not the name")
        XCTAssertEqual(rows.first { $0.name == "tomatoes" }?.aisle, .produce)
        XCTAssertEqual(ShoppingAisle.aisle(forAddedText: "1 can black beans"), .canned)
        XCTAssertEqual(ShoppingAisle.aisle(forAddedText: "Tomatoes, 2 cans"), .canned)

        XCTAssertEqual(ShoppingAisle.aisle(for: "tomatoes", unit: "can"), .canned)
        XCTAssertEqual(ShoppingAisle.aisle(for: "beans", unit: "cans"), .canned)
        XCTAssertEqual(ShoppingAisle.aisle(for: "salsa", unit: "jar"), .canned)
        XCTAssertEqual(ShoppingAisle.aisle(for: "tomatoes"), .produce)
    }

    func testAnAddedItemWithNoParsedItemIsOther() {
        let context = makeContext()
        ShoppingListEdits.add("paper towels", in: context)
        XCTAssertEqual(ShoppingListEdits.rows(in: context).map(\.aisle), [.other])
    }

    func testSharedTextFollowsTheSwitch() throws {
        let context = makeContext()
        plan("Salad", lines: ["300 g spinach", "2 lemons", "1 tsp salt"], in: context)
        ShoppingListEdits.add("paper towels", in: context)
        let rows = ShoppingListEdits.rows(in: context)

        XCTAssertEqual(ShoppingRows.text(rows, grouped: true), """
            Shopping list
            Produce
              [ ] lemons, 2
              [ ] spinach, 300 g
            Spices
              [ ] salt, 1 tsp
            Other
              [ ] paper towels
            """)
        XCTAssertEqual(ShoppingRows.text(rows, grouped: false), """
            Shopping list
            [ ] lemons, 2
            [ ] paper towels
            [ ] salt, 1 tsp
            [ ] spinach, 300 g
            """)
        XCTAssertEqual(ShoppingRows.text(rows, grouped: false), ShoppingRows.text(rows),
                       "off is what Share sent before aisles")
    }

    func testGroupingKeepsTicksAndAmounts() throws {
        let context = makeContext()
        plan("Bowl", lines: ["200 g rice", "300 g spinach", "1 cup milk", "2 eggs"], in: context)
        ShoppingListEdits.add("Oat milk", in: context)
        ShoppingListEdits.toggle("rice", in: context)
        let rows = ShoppingListEdits.rows(in: context)
        let regrouped = ShoppingRows.grouped(rows).flatMap(\.rows)

        XCTAssertEqual(Set(regrouped.map(\.tickKey)), Set(rows.map(\.tickKey)), "no line lost or doubled")
        XCTAssertEqual(regrouped.count, rows.count)
        for row in regrouped {
            let flat = try XCTUnwrap(rows.first { $0.tickKey == row.tickKey })
            XCTAssertEqual(row, flat, "grouping changes no amount, tick or note")
        }
        for group in ShoppingRows.grouped(rows) {
            let order = rows.filter { $0.aisle == group.aisle }.map(\.tickKey)
            XCTAssertEqual(group.rows.map(\.tickKey), order, "the list's own order inside an aisle")
        }
    }

    func testNoteStaysWithItsLineWhenGrouped() throws {
        let context = makeContext()
        plan("Salad", lines: ["300 g spinach", "2 lemons"], in: context)
        let lemons = try XCTUnwrap(ShoppingListEdits.rows(in: context).first { $0.name == "lemons" })
        ShoppingListEdits.setNote("unwaxed", on: lemons, in: context)
        let produce = try XCTUnwrap(ShoppingRows.grouped(ShoppingListEdits.rows(in: context)).first)
        XCTAssertEqual(produce.aisle, .produce)
        XCTAssertEqual(produce.rows.first { $0.name == "lemons" }?.note, "unwaxed")
        XCTAssertNil(produce.rows.first { $0.name == "spinach" }?.note)
    }

    func testEmptyAislesHaveNoHeading() {
        let context = makeContext()
        plan("Toast", lines: ["2 slices bread"], in: context)
        XCTAssertEqual(ShoppingRows.grouped(ShoppingListEdits.rows(in: context)).map(\.aisle), [.bakery])
    }
}
