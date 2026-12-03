import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// "Add all to the list" (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 30, and "Behavior to pin in tests" 8): the recipes shown -- chip and
/// search both -- at the chosen servings, one aggregated set of added lines.
@MainActor
final class AddAllToListTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    @discardableResult
    private func recipe(_ name: String, servings: Double, lines: [String], in context: ModelContext) -> Recipe {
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

    private func items(in context: ModelContext) -> [AddedShoppingItem] {
        (try? context.fetch(FetchDescriptor<AddedShoppingItem>())) ?? []
    }

    /// Review focus 5: search text and a chip. Only the recipes shown go, as
    /// one aggregate: the onion two of them share is one line.
    func testAddAllUsesTheRecipesShown() throws {
        let context = makeContext()
        let turkey = recipe("Roast turkey", servings: 8, lines: ["4000 g turkey", "1 onion"], in: context)
        let stuffing = recipe("Cornbread stuffing", servings: 6, lines: ["300 g cornbread", "1 onion"], in: context)
        let sauce = recipe("Cranberry sauce", servings: 4, lines: ["340 g cranberries"], in: context)
        let chili = recipe("Turkey chili", servings: 6, lines: ["500 g ground turkey", "1 onion"], in: context)
        let tags: [UUID: [String]] = [turkey.id: ["Thanksgiving"], stuffing.id: ["Thanksgiving"],
                                      sauce.id: ["Thanksgiving"], chili.id: ["dinner"]]
        let all = [stuffing, sauce, turkey, chili]

        XCTAssertEqual(Set(AddAllToList.shown(all, query: "", chip: "Thanksgiving", tags: tags).map(\.id)),
                       [turkey.id, stuffing.id, sauce.id])
        // "turkey" finds the roast and the chili; the chip keeps the roast.
        let shown = AddAllToList.shown(all, query: "turkey", chip: "thanksgiving", tags: tags)
        XCTAssertEqual(shown.map(\.id), [turkey.id])

        let both = AddAllToList.shown(all, query: "o", chip: "Thanksgiving", tags: tags)
        XCTAssertEqual(Set(both.map(\.id)), [turkey.id, stuffing.id], "Cranberry sauce has no o in its title or lines")

        let added = ShoppingListEdits.addAll(both.map { (recipe: $0, servings: $0.servings) }, in: context)
        let expected = ShoppingList.build(portions: both.map { (recipe: $0, servings: $0.servings) })
            .map(ShoppingList.addedItemText)
        XCTAssertEqual(added.map(\.text), expected)
        XCTAssertEqual(items(in: context).map(\.text).sorted(), expected.sorted())
        XCTAssertEqual(items(in: context).filter { $0.text.hasPrefix("onion") }.count, 1,
                       "one aggregated set: the shared onion is one line, \(expected)")
        XCTAssertFalse(items(in: context).contains { $0.text.contains("cranberr") })
        XCTAssertTrue(try context.fetch(FetchDescriptor<PlannedMeal>()).isEmpty, "no meal is booked")
    }

    /// Each recipe at its own servings: what each would add on its own at
    /// those servings, aggregated.
    func testServingsScaleEachRecipe() {
        let context = makeContext()
        let turkey = recipe("Roast turkey", servings: 8, lines: ["4000 g turkey"], in: context)
        let sauce = recipe("Cranberry sauce", servings: 4, lines: ["340 g cranberries"], in: context)
        let texts = AddAllToList.texts([(recipe: turkey, servings: 4), (recipe: sauce, servings: 8)])
        XCTAssertEqual(Set(texts), ["turkey, 2000 g", "cranberries, 680 g"])
    }

    /// Added lines never merge with what is already on the list.
    func testAddedTwiceIsTwice() {
        let context = makeContext()
        let toast = recipe("Toast", servings: 1, lines: ["2 slices bread"], in: context)
        ShoppingListEdits.addAll([(recipe: toast, servings: 1)], in: context)
        ShoppingListEdits.addAll([(recipe: toast, servings: 1)], in: context)
        XCTAssertEqual(items(in: context).count, 2)
    }

    func testTheWords() {
        XCTAssertEqual(AddAllToList.title, "Add all to the list")
        XCTAssertEqual(AddAllToList.header(tag: "Thanksgiving", count: 5), "Thanksgiving · 5 recipes")
        XCTAssertEqual(AddAllToList.header(tag: "Thanksgiving", count: 1), "Thanksgiving · 1 recipe")
        XCTAssertEqual(AddAllToList.noIngredients, "No ingredients")
    }
}
