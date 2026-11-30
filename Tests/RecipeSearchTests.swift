import XCTest
import SwiftData
import LiftCore
@testable import Lift

/// The recipe list's search: title or any ingredient line as written,
/// case-insensitive, a plain substring -- LIFT web's `recipeMatchesQuery`.
@MainActor
final class RecipeSearchTests: XCTestCase {

    private var context: ModelContext!

    override func setUp() {
        super.setUp()
        context = ModelContext(LiftStore.makeContainer(inMemory: true))
    }

    private func recipe(_ name: String, _ lines: [String]) -> Recipe {
        let recipe = Recipe(name: name)
        context.insert(recipe)
        for (index, line) in lines.enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: index)
            ingredient.recipe = recipe
            context.insert(ingredient)
        }
        try? context.save()
        return recipe
    }

    func testSearchMatchesTitleAndIngredient() {
        let chili = recipe("Beef chili", ["500 g beef mince", "1 can kidney beans"])
        let oats = recipe("Overnight oats", ["80 g rolled oats", "200 ml milk"])

        XCTAssertTrue(RecipeSearch.matches(chili, query: "chili"))
        XCTAssertFalse(RecipeSearch.matches(oats, query: "chili"))

        XCTAssertTrue(RecipeSearch.matches(chili, query: "kidney"), "an ingredient line as written")
        XCTAssertTrue(RecipeSearch.matches(oats, query: "200 ml"), "the raw line, amounts and all")
        XCTAssertFalse(RecipeSearch.matches(chili, query: "milk"))
        XCTAssertTrue(RecipeSearch.matches(oats, query: "night o"), "a plain substring, mid-word")
    }

    func testSearchIsCaseInsensitive() {
        let chili = recipe("Beef Chili", ["1 can Kidney Beans"])
        XCTAssertTrue(RecipeSearch.matches(chili, query: "CHILI"))
        XCTAssertTrue(RecipeSearch.matches(chili, query: "beef chili"))
        XCTAssertTrue(RecipeSearch.matches(chili, query: "kidney BEANS"))
    }

    func testEmptyQueryMatchesAll() {
        let chili = recipe("Beef chili", [])
        let bare = recipe("", [])
        for query in ["", "   ", "\n"] {
            XCTAssertTrue(RecipeSearch.matches(chili, query: query))
            XCTAssertTrue(RecipeSearch.matches(bare, query: query))
        }
    }

    func testTheQueryIsTrimmedButNotFuzzy() {
        let chili = recipe("Beef chili", [])
        XCTAssertTrue(RecipeSearch.matches(chili, query: "  chili "))
        XCTAssertFalse(RecipeSearch.matches(chili, query: "chilli"), "no fuzzy match")
        XCTAssertFalse(RecipeSearch.matches(chili, query: "beef  chili"), "no ranking or token games")
    }
}
