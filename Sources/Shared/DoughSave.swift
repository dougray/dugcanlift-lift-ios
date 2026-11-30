import Foundation
import SwiftData
import LiftCore

/// Save as recipe: a dough becomes an ordinary recipe, so the plan, the
/// shopping list, Cook mode and the editor's costing all work on it with no
/// special case anywhere.
///
/// Kept out of the view, for the reason `RecipeMacroEntry` is: this decides
/// what lands in somebody's recipe library, and a rule in a view cannot be
/// tested.
enum DoughSave {

    /// Inserts and saves the recipe, then returns it for the editor to open.
    ///
    /// - The title is in the person's unit ("Neapolitan dough, 6 × 425 g"),
    ///   the lines always grams, written by the kit in the form
    ///   `IngredientParser` reads back in any locale.
    /// - Each line goes through `IngredientParser.parse`, exactly as the
    ///   editor's Save reads a typed line, so a dough line and a typed line
    ///   cannot be read two ways.
    /// - Servings are the pieces, and the weight is `T`, so a serving is one
    ///   piece of dough.
    /// - No nutrition: no flour is assumed. The editor can cost "bread flour"
    ///   from the reference data like any other line; until then the recipe
    ///   says its macros are not set.
    @discardableResult
    static func recipe(from input: DoughInput, unit: DoughUnit, context: ModelContext) throws -> Recipe {
        let recipe = Recipe(name: DoughFormula.recipeTitle(input, unit: unit),
                            servings: Double(input.pieces),
                            steps: DoughFormula.steps(input),
                            nutritionPerServing: nil)
        recipe.totalWeightGrams = input.totalGrams > 0 ? input.totalGrams : nil
        context.insert(recipe)
        for (index, line) in DoughFormula.recipeLines(input).enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: index)
            ingredient.recipe = recipe
            context.insert(ingredient)
        }
        try context.save()
        return recipe
    }
}
