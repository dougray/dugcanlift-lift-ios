import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Lift

/// Duplicate a recipe (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 31, and "Behavior to pin in tests" 1 and 9).
///
/// `Tests/Fixtures/copy-name-cases.json` is dugcanlift-kit's
/// `data/copy-name-cases.json`, copied byte for byte with its `.sha256`. Never
/// regenerate either from Swift.
@MainActor
final class RecipeDuplicationTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private func isolatedDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "RecipeDuplicationTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func chili(in context: ModelContext) -> Recipe {
        let recipe = Recipe(name: "Turkey chili", servings: 6, steps: ["Brown the turkey.", "Simmer."],
                            sourceURL: URL(string: "https://example.com/chili"), sourceAuthor: "A. Cook",
                            nutritionPerServing: NutritionFacts(calories: 420, proteinG: 38, carbsG: 30, fatG: 14,
                                                                fiberG: 9),
                            nutritionIsEstimated: true, sourceTranscript: "Today we make chili",
                            createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        recipe.prepMinutes = 15
        recipe.cookMinutes = 45
        recipe.totalWeightGrams = 2400
        context.insert(recipe)
        let lines = [
            RecipeIngredient(rawText: "500 g ground turkey", item: "ground turkey", qty: 500, unit: "g",
                             grams: 500, foodRefID: "usda:1", isOptional: false, note: nil, sortOrder: 0),
            RecipeIngredient(rawText: "1 can beans", item: "beans", qty: 1, unit: "can", grams: nil,
                             foodRefID: nil, isOptional: true, note: "drained", sortOrder: 1)
        ]
        for line in lines {
            context.insert(line)
            line.recipe = recipe
        }
        try? context.save()
        return recipe
    }

    private func ordered(_ recipe: Recipe) -> [RecipeIngredient] {
        (recipe.ingredients ?? []).sorted { $0.sortOrder < $1.sortOrder }
    }

    func testDuplicateRecipeCopiesEveryField() throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        let original = chili(in: context)
        let copy = RecipeDuplication.duplicate(original, among: [original], in: context,
                                               tags: RecipeTagStore(defaults: defaults))

        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "Turkey chili copy")
        XCTAssertGreaterThan(copy.createdAt, original.createdAt, "createdAt is now")
        XCTAssertEqual(copy.servings, original.servings)
        XCTAssertEqual(copy.prepMinutes, 15)
        XCTAssertEqual(copy.cookMinutes, 45)
        XCTAssertEqual(copy.steps, original.steps)
        XCTAssertEqual(copy.nutritionPerServing, original.nutritionPerServing)
        XCTAssertEqual(copy.nutritionIsEstimated, true)
        XCTAssertEqual(copy.totalWeightGrams, 2400)
        XCTAssertEqual(copy.sourceURL, original.sourceURL, "credit stays with a variation")
        XCTAssertEqual(copy.sourceAuthor, "A. Cook")
        XCTAssertEqual(copy.sourceTranscript, "Today we make chili")

        let a = ordered(original), b = ordered(copy)
        XCTAssertEqual(b.count, 2)
        XCTAssertTrue(Set(a.map(\.id)).isDisjoint(with: b.map(\.id)), "each ingredient a new row")
        for (x, y) in zip(a, b) {
            XCTAssertEqual(y.rawText, x.rawText)
            XCTAssertEqual(y.item, x.item)
            XCTAssertEqual(y.qty, x.qty)
            XCTAssertEqual(y.unit, x.unit)
            XCTAssertEqual(y.grams, x.grams)
            XCTAssertEqual(y.foodRefID, x.foodRefID)
            XCTAssertEqual(y.isOptional, x.isOptional)
            XCTAssertEqual(y.note, x.note)
            XCTAssertEqual(y.sortOrder, x.sortOrder)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Recipe>()), 2, "saved at once")
    }

    func testDuplicateRecipeCopiesTags() {
        let context = makeContext()
        let defaults = isolatedDefaults()
        let store = RecipeTagStore(defaults: defaults)
        let original = chili(in: context)
        store.set(["dinner", "Thanksgiving"], for: original.id)

        let copy = RecipeDuplication.duplicate(original, among: [original], in: context, tags: store)
        XCTAssertEqual(store.tags(for: copy.id), ["dinner", "Thanksgiving"])

        // An untagged recipe's copy writes no tag entry at all.
        let plain = Recipe(name: "Toast")
        context.insert(plain)
        let plainCopy = RecipeDuplication.duplicate(plain, among: [original, copy, plain], in: context, tags: store)
        XCTAssertNil(store.all()[plainCopy.id])
    }

    func testDeletingEitherLeavesTheOtherWhole() throws {
        let context = makeContext()
        let defaults = isolatedDefaults()
        let store = RecipeTagStore(defaults: defaults)
        let original = chili(in: context)
        store.set(["dinner"], for: original.id)
        let copy = RecipeDuplication.duplicate(original, among: [original], in: context, tags: store)

        RecipeDeletion.delete(original, in: context, tags: store)
        XCTAssertEqual(ordered(copy).count, 2)
        XCTAssertEqual(store.tags(for: copy.id), ["dinner"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RecipeIngredient>()), 2)

        let again = chili(in: context)
        store.set(["lunch"], for: again.id)
        let second = RecipeDuplication.duplicate(again, among: [again, copy], in: context, tags: store)
        RecipeDeletion.delete(second, in: context, tags: store)
        XCTAssertEqual(ordered(again).count, 2)
        XCTAssertEqual(store.tags(for: again.id), ["lunch"])
    }

    func testDuplicateBooksNothing() throws {
        let context = makeContext()
        let original = chili(in: context)
        context.insert(PlannedMeal(recipe: original, mealType: .dinner, plannedFor: .now))
        try context.save()
        _ = RecipeDuplication.duplicate(original, among: [original], in: context,
                                        tags: RecipeTagStore(defaults: isolatedDefaults()))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannedMeal>()), 1)
    }

    func testTheWords() {
        XCTAssertEqual(RecipeDuplication.duplicate, "Duplicate")
        XCTAssertEqual(RecipeDuplication.accessibilityName("Turkey chili"), "Duplicate Turkey chili")
    }

    // MARK: - The kit's copy names

    private struct Fixture: Decodable {
        let cases: [Case]
        struct Case: Decodable {
            let id: String
            let name: String
            let existing: [String]
            let expect: String
        }
    }

    private func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "copy-name-cases", withExtension: "json"),
                                "Tests/Fixtures/copy-name-cases.json is the kit's fixture, copied verbatim")
        return try Data(contentsOf: url)
    }

    func testCopyNameFixtureChecksum() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "copy-name-cases", withExtension: "sha256"))
        let pinned = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try fixtureData()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, "copy dugcanlift-kit/data/copy-name-cases.json AND .sha256 over together")
    }

    /// Every case through the app's own wiring: a recipe named `name`, the
    /// library holding `existing`, Duplicate.
    func testDuplicateNamesFollowTheKit() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: fixtureData())
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 16)
        for c in fixture.cases {
            let context = makeContext()
            let library = c.existing.map { name -> Recipe in
                let recipe = Recipe(name: name)
                context.insert(recipe)
                return recipe
            }
            let original = Recipe(name: c.name)
            context.insert(original)
            let copy = RecipeDuplication.duplicate(original, among: library, in: context,
                                                   tags: RecipeTagStore(defaults: isolatedDefaults("names-\(c.id)")))
            XCTAssertEqual(copy.name, c.expect, c.id)
        }
    }
}
