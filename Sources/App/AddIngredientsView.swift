import SwiftUI
import SwiftData
import LiftCore

/// "Add ingredients to the list", from a recipe card's menu: a servings
/// stepper that starts at the recipe's own servings (0.5 at a time, never
/// under 0.5), then Add. One added line per line the plan's list would give
/// for a meal at those servings (`ShoppingRows.ingredientTexts`), and no meal
/// is booked. The confirmation is the shared "Added n items to the list", with
/// Undo.
struct AddIngredientsView: View {
    let recipe: Recipe

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var servings: Double

    static let step = 0.5
    static let minimum = 0.5

    /// The recipe's servings, held to the stepper's floor.
    static func startingServings(for recipe: Recipe) -> Double {
        max(recipe.servings, minimum)
    }

    init(recipe: Recipe) {
        self.recipe = recipe
        _servings = State(initialValue: Self.startingServings(for: recipe))
    }

    var body: some View {
        let lines = ShoppingRows.ingredientTexts(for: recipe, servings: servings)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                    Text(recipe.name)
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.accentText)

                    Stepper(value: $servings, in: Self.minimum...1000, step: Self.step) {
                        Text(CookFormat.servingsLabel(servings))
                            .font(Theme.body)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .padding(Theme.cardPadding)
                    .liftCardBackground()

                    if lines.isEmpty {
                        Text("This recipe has no ingredients to add.")
                            .font(Theme.detail)
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(Theme.detail)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.cardPadding)
                        .liftCardBackground()
                    }

                    Button(action: add) {
                        Text(ShoppingWords.add)
                            .scaledFont(size: 16, weight: .bold)
                            .foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    }
                    .buttonStyle(.plain)
                    .disabled(lines.isEmpty)
                    .opacity(lines.isEmpty ? 0.55 : 1)
                }
                .padding(16)
                .readableContentWidth()
            }
            .liftScreen()
            .navigationTitle(ShoppingWords.addIngredients)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        let items = ShoppingListEdits.addIngredients(of: recipe, servings: servings, in: context)
        let ids = items.map(\.id)
        dismiss()
        guard !ids.isEmpty else { return }
        UndoToastCenter.shared.show(ShoppingWords.added(ids.count)) { [context] in
            ShoppingListEdits.remove(ids, in: context)
        }
    }
}
