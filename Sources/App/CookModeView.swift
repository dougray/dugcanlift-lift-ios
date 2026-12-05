import SwiftUI
import LiftCore

/// Cook mode: a recipe one step at a time, in large type, with the screen
/// held on.
///
/// The rules -- paging, the step label, the servings stepper and the scaled
/// ingredient lines -- are the kit's `CookMode`, which all six Cook builds
/// share; this is only the screen. Numbers written inside a step are never
/// scaled: only the Ingredients sheet's lines are.
///
/// The screen is held through `ScreenHold` while this is open and the app is
/// in front, and let go on close and in the background, so closing it during
/// a live session leaves the session's own hold alone.
struct CookModeView: View {
    let recipe: Recipe
    /// The recipe has no steps and the person tapped Edit.
    let onEdit: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var mode: CookMode
    @State private var showingIngredients = false

    init(recipe: Recipe, onEdit: @escaping () -> Void) {
        self.recipe = recipe
        self.onEdit = onEdit
        _mode = State(initialValue: CookMode(steps: recipe.steps, recipeServings: recipe.servings))
    }

    var body: some View {
        NavigationStack {
            Group {
                if mode.hasSteps { steps } else { noSteps }
            }
            .background(Theme.background)
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CookModeWords.done) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(CookModeWords.ingredients) { showingIngredients = true }
                }
            }
            .sheet(isPresented: $showingIngredients) {
                ingredientsSheet.liftAppearance()
            }
        }
        .onAppear { hold(scenePhase == .active) }
        .onDisappear { hold(false) }
        .onChange(of: scenePhase) { _, phase in hold(phase == .active) }
    }

    private func hold(_ holding: Bool) {
        ScreenHold.shared.set(.cookMode, holding: holding)
    }

    // MARK: Steps

    private var steps: some View {
        VStack(spacing: 0) {
            Text(mode.stepLabel)
                .font(Theme.sectionLabel)
                .foregroundStyle(Theme.accentText)
                .padding(.top, 12)

            // Swipe between steps; Back and Next under them do the same.
            TabView(selection: Binding(get: { mode.index }, set: { mode.go(to: $0) })) {
                ForEach(Array(mode.steps.enumerated()), id: \.offset) { index, step in
                    // A long step scrolls inside its page rather than being cut off.
                    ScrollView {
                        Text(step)
                            .scaledFont(size: 28, weight: .regular)
                            .foregroundStyle(Theme.textPrimary)
                            .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 20)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 12) {
                Button {
                    withAnimation { mode.back() }
                } label: {
                    Text(CookModeWords.back)
                        .foregroundStyle(mode.canGoBack ? Theme.accentText : Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.bordered)
                .disabled(!mode.canGoBack)

                Button {
                    withAnimation { mode.next() }
                } label: {
                    Text(CookModeWords.next)
                        .foregroundStyle(mode.canGoNext ? Theme.onAccent : Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!mode.canGoNext)
            }
            .tint(Theme.accent)
            .font(Theme.control)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .frame(maxWidth: AdaptiveLayout.readableWidth)
        }
    }

    private var noSteps: some View {
        VStack(spacing: 16) {
            Text(CookMode.noSteps)
                .font(Theme.body)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                dismiss()
                onEdit()
            } label: {
                Text(CookModeWords.edit).foregroundStyle(Theme.onAccent)
            }
            .font(Theme.control)
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Ingredients

    private func servingsButton(_ symbol: String, label: String, delta: Double, enabled: Bool) -> some View {
        Button {
            mode.stepServings(by: delta)
        } label: {
            Image(systemName: symbol)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(enabled ? Theme.accentText : Theme.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private var ingredientsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Two buttons rather than a `Stepper`, so each carries its
                    // own spoken label.
                    HStack {
                        Text(CookFormat.servingsLabel(mode.servings))
                            .font(Theme.body)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        servingsButton("minus", label: CookModeWords.servingFewer, delta: -1,
                                       enabled: mode.servings > 1)
                        servingsButton("plus", label: CookModeWords.servingMore, delta: 1, enabled: true)
                    }
                    .padding(Theme.cardPadding)
                    .liftCardBackground()

                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(mode.ingredientLines(recipe.ingredients ?? []).enumerated()),
                                id: \.offset) { _, line in
                            Text(line)
                                .scaledFont(size: 20, weight: .regular)
                                .foregroundStyle(Theme.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(Theme.cardPadding)
                    .liftCardBackground()
                }
                .padding(16)
                .readableContentWidth()
            }
            .background(Theme.background)
            .navigationTitle(CookModeWords.ingredients)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingIngredients = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Cook mode's words, shared by all six Cook builds: change them in all or in
/// none. "Step n of m" is `CookMode.stepLabel` and the empty state is
/// `CookMode.noSteps`, both the kit's.
enum CookModeWords {
    static let cook = String(localized: "Cook")
    /// Closes Cook mode; the same word in every build (Doug, 2026-12-02).
    static let done = String(localized: "Done")
    /// The servings stepper's spoken labels.
    static let servingFewer = String(localized: "One serving fewer")
    static let servingMore = String(localized: "One serving more")
    static let back = String(localized: "Back")
    static let next = String(localized: "Next")
    static let ingredients = String(localized: "Ingredients")
    static let edit = String(localized: "Edit")
}
