import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// Recipe tags on LIFT iPhone (LIFT superproject,
/// `docs/superpowers/plans/2026-11-12-recime-3-tags.md`, Tasks 2-3): the
/// side-car, the delete sweep, and `tags` in the backup. The rules themselves
/// are the kit's `RecipeTags`. Every test passes its own `UserDefaults` suite:
/// `.standard` in a test is the installed app's own preferences.
@MainActor
final class RecipeTagsTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "RecipeTagsTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func file(_ recipes: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "v": 1, "app": "lift", "saved": "2026-11-30", "data": ["recipes": recipes]
        ])
    }

    private func recipes(in data: Data) throws -> [[String: Any]] {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap((root["data"] as? [String: Any])?["recipes"] as? [[String: Any]])
    }

    // MARK: The side-car

    func testSetNormalizesAndEmptyRemovesTheKey() {
        let defaults = isolatedDefaults()
        let store = RecipeTagStore(defaults: defaults)
        let id = UUID()
        store.set(["  dinner\n", " ", "Dinner", "meal prep"], for: id)
        XCTAssertEqual(store.tags(for: id), ["dinner", "meal prep"])
        store.set([" "], for: id)
        XCTAssertEqual(store.tags(for: id), [])
        XCTAssertNil(defaults.object(forKey: RecipeTagStore.storageKey), "no key at all, never {}")
    }

    func testJunkInTheSideCarReadsAsNoTags() {
        let defaults = isolatedDefaults()
        let good = UUID()
        let junk: [String: Any] = ["not-a-uuid": ["x"], good.uuidString: ["quick", 3], UUID().uuidString: "dinner"]
        defaults.set(try? JSONSerialization.data(withJSONObject: junk), forKey: RecipeTagStore.storageKey)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).all(), [good: ["quick"]])
        defaults.set(Data("nonsense".utf8), forKey: RecipeTagStore.storageKey)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).all(), [:])
    }

    func testTheWords() {
        XCTAssertEqual(TagWords.tags, "Tags")
        XCTAssertEqual(TagWords.addTag, "Add tag")
        XCTAssertEqual(TagWords.all, "All")
        XCTAssertEqual(RecipeTagStore.maxTypedLength, 40)
    }

    func testAVanishedTagFallsBackToAll() {
        let chips = RecipeTags.chips([["dinner"], ["Quick"]])
        XCTAssertEqual(RecipeTags.selection(after: "quick", chips: chips), "Quick")
        XCTAssertNil(RecipeTags.selection(after: "brunch", chips: chips))
    }

    // MARK: Delete

    func testDeletingARecipeSweepsItsTags() throws {
        let defaults = isolatedDefaults()
        let store = RecipeTagStore(defaults: defaults)
        let context = makeContext()
        let kept = Recipe(name: "Oats", servings: 1)
        let gone = Recipe(name: "Chilli", servings: 4)
        context.insert(kept)
        context.insert(gone)
        try context.save()
        store.set(["breakfast"], for: kept.id)
        store.set(["dinner"], for: gone.id)

        RecipeDeletion.delete(gone, in: context, tags: store)
        XCTAssertEqual(store.all(), [kept.id: ["breakfast"]])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).map(\.name), ["Oats"])
    }

    // MARK: The backup

    func testExportWritesTagsAndOmitsEmpty() throws {
        let defaults = isolatedDefaults()
        let context = makeContext()
        let tagged = Recipe(name: "Chilli", servings: 4)
        let plain = Recipe(name: "Oats", servings: 1)
        context.insert(tagged)
        context.insert(plain)
        try context.save()
        RecipeTagStore(defaults: defaults).set(["Dinner", "meal prep"], for: tagged.id)

        let byName = Dictionary(uniqueKeysWithValues: try recipes(in: BackupStore.build(
            context: context, defaults: defaults))
            .map { ($0["name"] as? String ?? "", $0) })
        XCTAssertEqual(byName["Chilli"]?["tags"] as? [String], ["Dinner", "meal prep"])
        XCTAssertNil(byName["Oats"]?["tags"], "omitted when empty, never []")
    }

    func testRestoreUnionsIgnoringCase() throws {
        let defaults = isolatedDefaults()
        let context = makeContext()
        let recipe = Recipe(name: "Chilli", servings: 4)
        context.insert(recipe)
        try context.save()
        let store = RecipeTagStore(defaults: defaults)
        store.set(["Dinner"], for: recipe.id)

        XCTAssertTrue(BackupStore.restore(context: context, from: try file([
            ["id": recipe.id.uuidString, "name": "Chilli", "servings": 4, "tags": ["dinner", "meal prep"]]
        ]), defaults: defaults).ok)
        XCTAssertEqual(store.tags(for: recipe.id), ["Dinner", "meal prep"], "local spelling kept, nothing doubled")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).count, 1)
    }

    func testRestoreTakesTagsForANewRecipe() throws {
        let defaults = isolatedDefaults()
        let context = makeContext()
        let id = UUID()
        XCTAssertTrue(BackupStore.restore(context: context, from: try file([
            ["id": id.uuidString, "name": "Chilli", "servings": 4, "tags": ["dinner"]]
        ]), defaults: defaults).ok)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).tags(for: id), ["dinner"])
    }

    func testAFileWithoutTagsChangesNothing() throws {
        let defaults = isolatedDefaults()
        let context = makeContext()
        let recipe = Recipe(name: "Chilli", servings: 4)
        context.insert(recipe)
        try context.save()
        RecipeTagStore(defaults: defaults).set(["Dinner"], for: recipe.id)
        XCTAssertTrue(BackupStore.restore(context: context, from: try file([
            ["id": recipe.id.uuidString, "name": "Chilli", "servings": 4],
            ["id": UUID().uuidString, "name": "Oats", "servings": 1]
        ]), defaults: defaults).ok)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).all(), [recipe.id: ["Dinner"]])
    }

    func testLenientTagsInAFile() throws {
        let defaults = isolatedDefaults()
        let context = makeContext()
        let a = UUID(), b = UUID()
        XCTAssertTrue(BackupStore.restore(context: context, from: try file([
            ["id": a.uuidString, "name": "A", "servings": 1, "tags": [1, "quick", NSNull(), " "]],
            ["id": b.uuidString, "name": "B", "servings": 1, "tags": "quick"]
        ]), defaults: defaults).ok)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).all(), [a: ["quick"]])
    }

    /// A tag reaches no list and no amount: the shopping list is the same
    /// with and without one.
    func testATagNeverReachesTheShoppingList() throws {
        let defaults = isolatedDefaults()
        let context = makeContext()
        let recipe = Recipe(name: "Salad", servings: 1)
        context.insert(recipe)
        let line = IngredientParser.parse("300 g spinach", sortOrder: 0)
        line.recipe = recipe
        context.insert(line)
        context.insert(PlannedMeal(recipe: recipe, mealType: .lunch, plannedFor: .now, servings: 1))
        try context.save()
        let before = ShoppingRows.text(ShoppingListEdits.rows(in: context), grouped: true)
        RecipeTagStore(defaults: defaults).set(["lunch", "green"], for: recipe.id)
        XCTAssertEqual(ShoppingRows.text(ShoppingListEdits.rows(in: context), grouped: true), before)
    }
}
