import SwiftUI
import SwiftData
import LiftCore

/// "Add all to the list": a collection is a tag (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 30), and this is the one thing tags did not already give. With a
/// tag chip selected, the recipes shown -- the chip and any search text both
/// apply -- go on the shopping list together, each at its own servings.
///
/// The rules live here with no view in them, for the reason `ShoppingRows`
/// has none.
enum AddAllToList {

    static let title = String(localized: "Add all to the list")
    static let noIngredients = String(localized: "No ingredients")

    /// "Thanksgiving · 5 recipes".
    static func header(tag: String, count: Int) -> String {
        "\(tag) · " + String(localized: "\(count) recipes")

    }

    /// The recipes the list shows: the search text AND the chip. The list
    /// itself reads this, so the sheet can never take a recipe the person
    /// cannot see.
    static func shown(_ recipes: [Recipe], query: String, chip: String?,
                      tags: [UUID: [String]]) -> [Recipe] {
        recipes.filter {
            RecipeSearch.matches($0, query: query) && RecipeTags.matches(tags[$0.id] ?? [], chip: chip)
        }
    }

    /// One set of lines for every recipe at its servings, through the kit's
    /// aggregate that the plan's list and "Add ingredients" use, each worded
    /// as an added line is.
    static func texts(_ portions: [(recipe: Recipe, servings: Double)]) -> [String] {
        ShoppingList.build(portions: portions).map(ShoppingList.addedItemText)
    }
}

extension ShoppingListEdits {
    /// "Add all to the list": the aggregate of every portion, added as added
    /// lines exactly as "Add ingredients" adds them. They never merge with what
    /// is already on the list, and no meal is booked.
    @discardableResult
    static func addAll(_ portions: [(recipe: Recipe, servings: Double)], in context: ModelContext,
                       now: Date = .now) -> [AddedShoppingItem] {
        let items = AddAllToList.texts(portions).map { AddedShoppingItem(text: $0, addedAt: now) }
        items.forEach(context.insert)
        try? context.save()
        return items
    }
}

/// The sheet: the recipes shown, each with the stepper "Add ingredients to
/// the list" has (0.5 a step, from the recipe's own servings, never under
/// 0.5), then Add.
struct AddAllToListView: View {
    let tag: String
    let recipes: [Recipe]

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var servings: [UUID: Double]

    init(tag: String, recipes: [Recipe]) {
        self.tag = tag
        self.recipes = recipes
        _servings = State(initialValue: Dictionary(
            recipes.map { ($0.id, AddIngredientsView.startingServings(for: $0)) },
            uniquingKeysWith: { first, _ in first }))
    }

    private var portions: [(recipe: Recipe, servings: Double)] {
        recipes.map { (recipe: $0, servings: servings[$0.id] ?? AddIngredientsView.startingServings(for: $0)) }
    }

    var body: some View {
        let lineCount = AddAllToList.texts(portions).count

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                    Text(AddAllToList.header(tag: tag, count: recipes.count))
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.accentText)

                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(recipes) { recipe in
                            row(recipe)
                        }
                    }
                    .padding(Theme.cardPadding)
                    .liftCardBackground()

                    Button(action: add) {
                        Text(ShoppingWords.add)
                            .scaledFont(size: 16, weight: .bold)
                            .foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    }
                    .buttonStyle(.plain)
                    .disabled(lineCount == 0)
                    .opacity(lineCount == 0 ? 0.55 : 1)
                }
                .padding(16)
                .readableContentWidth()
            }
            .liftScreen()
            .navigationTitle(AddAllToList.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ recipe: Recipe) -> some View {
        let binding = Binding(
            get: { servings[recipe.id] ?? AddIngredientsView.startingServings(for: recipe) },
            set: { servings[recipe.id] = $0 }
        )
        let hasIngredients = !(recipe.ingredients ?? []).isEmpty
        return VStack(alignment: .leading, spacing: 4) {
            Text(recipe.name)
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)
            Stepper(value: binding, in: AddIngredientsView.minimum...1000, step: AddIngredientsView.step) {
                Text(CookFormat.servingsLabel(binding.wrappedValue))
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
            }
            .accessibilityLabel(recipe.name)
            .accessibilityValue(CookFormat.servingsLabel(binding.wrappedValue))
            if !hasIngredients {
                Text(AddAllToList.noIngredients)
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func add() {
        let items = ShoppingListEdits.addAll(portions, in: context)
        let ids = items.map(\.id)
        dismiss()
        guard !ids.isEmpty else { return }
        UndoToastCenter.shared.show(ShoppingWords.added(ids.count)) { [context] in
            ShoppingListEdits.remove(ids, in: context)
        }
    }
}
