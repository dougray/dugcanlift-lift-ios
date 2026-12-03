import SwiftUI
import SwiftData
import LiftCore

/// Fill my week: the settings, then the review, then one Add (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 19). Nothing is booked until "Add N meals to the plan"; Back and
/// Cancel book nothing. The only verdict on a day is the day-totals lines,
/// which state numbers: no color, no score, no "best".
struct FillWeekView: View {
    /// The plan's shown days, in order.
    let days: [Date]
    let goal: PlanDayTotals.Figures?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PlannedMeal.plannedFor) private var planned: [PlannedMeal]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    @AppStorage(RecipeTagStore.storageKey) private var tagsData = Data()

    @State private var slots: [String] = FillWeekInput.slots(in: .standard)
    @State private var chip: String?
    @State private var review: FillWeekReview?
    /// The suggestion whose day and meal the recipe picker is choosing for.
    @State private var changing: FillWeekReview.Suggestion?

    private var tagsByRecipe: [UUID: [String]] { RecipeTagStore.decode(tagsData) }
    private var chips: [String] { RecipeTags.chips(recipes.map { tagsByRecipe[$0.id] ?? [] }) }
    private var recipesByID: [UUID: Recipe] {
        Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                    if let review {
                        reviewBody(review)
                    } else {
                        settings
                    }
                }
                .padding(16)
                .readableContentWidth()
            }
            .liftScreen()
            .navigationTitle(FillWeekWords.fillMyWeek)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(FillWeekWords.cancel) { dismiss() }
                }
            }
        }
        .sheet(item: $changing) { suggestion in
            RecipePickerView(recipes: recipes) { recipe, servings, grams in
                review?.replace(suggestion.id, with: recipe, servings: servings, amountGrams: grams)
                changing = nil
            }
            .liftAppearance()
        }
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: Theme.cardSpacing) {
            VStack(alignment: .leading, spacing: 4) {
                Text(FillWeekWords.intro)
                Text(FillWeekWords.nothingUntilAdded)
            }
            .font(Theme.body)
            .foregroundStyle(Theme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text(FillWeekWords.mealsToFill)
                    .font(Theme.sectionLabel)
                    .foregroundStyle(Theme.accentText)
                ForEach(MealType.allCases) { type in
                    Toggle(type.displayName, isOn: slotBinding(type))
                        .font(Theme.body)
                        .tint(Theme.accent)
                }
            }
            .padding(Theme.cardPadding)
            .liftCardBackground()

            if !chips.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(FillWeekWords.recipes)
                        .font(Theme.sectionLabel)
                        .foregroundStyle(Theme.accentText)
                    chipRow
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(FillWeekWords.rules)
                Text(FillWeekWords.mealTagRule)
            }
            .font(Theme.detail)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            primaryButton(FillWeekWords.suggest, enabled: !slots.isEmpty, action: suggest)
        }
    }

    private func slotBinding(_ type: MealType) -> Binding<Bool> {
        Binding(
            get: { slots.contains(type.rawValue) },
            set: { on in
                var next = slots.filter { $0 != type.rawValue }
                if on { next.append(type.rawValue) }
                slots = FillWeek.mealWords.filter(next.contains)
                FillWeekInput.setSlots(slots, in: .standard)
            }
        )
    }

    /// The recipe list's own chips, All selected to start.
    private var chipRow: some View {
        let selected = RecipeTags.selection(after: chip, chips: chips)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chipButton(TagWords.all, selected: selected == nil) { chip = nil }
                ForEach(chips, id: \.self) { name in
                    chipButton(name, selected: selected?.lowercased() == name.lowercased()) { chip = name }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func chipButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.detail.weight(.semibold))
                .foregroundStyle(selected ? Theme.onAccent : Theme.accentText)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(selected ? Theme.accent : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Theme.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func suggest() {
        let request = FillWeekInput.request(
            today: DayKey.today, days: days.map { DayKey.make(from: $0) }, slots: slots, goal: goal,
            chip: RecipeTags.selection(after: chip, chips: chips), recipes: recipes, tags: tagsByRecipe,
            planned: planned)
        review = FillWeekReview(result: FillWeek.suggest(request), recipes: recipes)
    }

    // MARK: Review

    @ViewBuilder
    private func reviewBody(_ review: FillWeekReview) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(review.summary, id: \.self) { line in
                Text(line)
                    .font(Theme.body)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        let byID = recipesByID
        ForEach(review.dayKeys, id: \.self) { key in
            daySection(key, review: review, recipes: byID)
        }

        if let title = review.addTitle {
            primaryButton(title, enabled: true) {
                review.book(recipes: byID, in: context)
                dismiss()
            }
        }

        Button(FillWeekWords.back) { self.review = nil }
            .font(Theme.body.weight(.semibold))
            .foregroundStyle(Theme.accentText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .buttonStyle(.plain)
    }

    private func daySection(_ key: String, review: FillWeekReview, recipes: [UUID: Recipe]) -> some View {
        let dayLabel = CookFormat.dayLabel(dayKey: key)
        let existing = PlanDayLines.meals(planned, dayKey: key)
        let suggested = review.suggestions(on: key)
        let lines = review.lines(dayKey: key, planned: planned, recipes: recipes, goal: goal)

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(dayLabel)
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.accentText)
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(lines, id: \.self) { line in
                            Text(line)
                                .font(Theme.detail)
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            ForEach(MealType.allCases) { type in
                let already = existing.filter { $0.mealType == type }
                let picks = suggested.filter { $0.mealType == type }
                if !already.isEmpty || !picks.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(type.displayName)
                            .font(Theme.detail)
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 70, alignment: .leading)
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(already) { meal in
                                Text(FillWeekWords.alreadyPlanned(meal.recipeName))
                                    .font(Theme.body)
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(picks) { pick in
                                suggestionRow(pick, dayLabel: dayLabel)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .liftCardBackground()
    }

    private func suggestionRow(_ pick: FillWeekReview.Suggestion, dayLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(pick.recipeName)
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                if let grams = pick.amountGrams {
                    Text("\(CookFormat.trimmed(grams.rounded())) g")
                        .font(Theme.detail)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Menu {
                        ForEach(FillWeekWords.servingOptions, id: \.self) { option in
                            Button(CookFormat.servingsLabel(option)) {
                                review?.setServings(option, for: pick.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(CookFormat.servingsLabel(pick.servings))
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .font(Theme.detail.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(FillWeekWords.servingsOf(pick.recipeName))
                    .accessibilityValue(CookFormat.servingsLabel(pick.servings))
                }

                Button(FillWeekWords.change) { changing = pick }
                    .font(Theme.detail.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
                    .accessibilityLabel(FillWeekWords.changeLabel(day: dayLabel, mealType: pick.mealType))

                Button(FillWeekWords.remove) { review?.remove(pick.id) }
                    .font(Theme.detail.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
                    .accessibilityLabel(FillWeekWords.removeLabel(pick.recipeName))
            }
        }
    }

    private func primaryButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .scaledFont(size: 16, weight: .bold)
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
    }
}
