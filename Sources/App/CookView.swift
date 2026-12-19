import SwiftUI
import SwiftData
import WidgetKit
import LiftCore

/// COOK — recipes, the week's plan, and the shopping list that falls out of it.
///
/// The client half. The trainer half is the COOK page in Coach, which authors
/// the same `PlannedMeal` shapes and sends them here as a link.
///
/// Segments rather than tabs: recipes, plan and shopping are one workflow —
/// pick recipes, place them on days, shop for what that adds up to — and
/// splitting them across the top bar would suggest they are separate places.
/// Dough comes last: a calculator that feeds the recipes, as it does on every
/// Cook build.
struct CookView: View {

    enum Section: String, CaseIterable, Identifiable {
        case recipes = "Recipes"
        case plan = "Plan"
        case shopping = "Shopping"
        case dough = "Dough"

        var id: String { rawValue }

        /// The section's name on screen. The raw value stays English: it is the id.
        var title: String {
            switch self {
            case .recipes: String(localized: "Recipes")
            case .plan: String(localized: "Plan")
            case .shopping: String(localized: "Shopping")
            case .dough: String(localized: "Dough")
            }
        }
    }

    @State private var section: Section = .recipes
    /// A dough just saved as a recipe, open in the editor so it can be costed.
    @State private var savedDough: Recipe?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Cook section", selection: $section) {
                ForEach(Section.allCases) { Text($0.title).tag($0) }

            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            // Four short words do not need a 1,300pt control.
            .readableContentWidth()

            // A switch, so leaving a section drops its view and its state: the
            // recipe search clears, and Dough starts again at Neapolitan.
            switch section {
            case .recipes:  RecipeListView()
            case .plan:     MealPlanView()
            case .shopping: ShoppingListView()
            case .dough:
                DoughView { recipe in
                    // Where LIFT web goes too: the recipe in its list, its
                    // editor open on top.
                    section = .recipes
                    savedDough = recipe
                }
            }
        }
        .liftScreen()
        .sheet(item: $savedDough) { recipe in
            RecipeEditorView(recipe: recipe).liftAppearance()
        }
    }
}

// MARK: - Recipes

struct RecipeListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Recipe.name) private var recipes: [Recipe]

    @State private var editing: Recipe?
    /// The recipe whose ingredients are going on the shopping list.
    @State private var addingToList: Recipe?
    /// The recipe open in Cook mode, and one to edit once it closes (its
    /// "Edit" when it has no steps): one presentation at a time.
    @State private var cooking: Recipe?
    @State private var editAfterCooking: Recipe?
    @State private var creatingNew = false
    @State private var showingFromSafari = false
    @State private var showingFromBrowser = false
    @State private var browsingCatalogue = false
    @State private var pasting = false
    @State private var pastingFromPhotos = false
    /// "Add all to the list" for the chip and search as they stand.
    @State private var addingAll = false
    /// Nothing stored: the field clears when the section changes.
    @State private var query = ""
    /// The tag chip, nil for All. Not remembered, and left alone by a search.
    @State private var tag: String?
    /// The tags side-car, watched so a chip appears the moment a tag is saved.
    @AppStorage(RecipeTagStore.storageKey) private var tagsData = Data()
    @Environment(\.pageWidth) private var pageWidth

    private var contentWidth: CGFloat { AdaptiveLayout.contentWidth(forPage: pageWidth) }

    private var tagsByRecipe: [UUID: [String]] { RecipeTagStore.decode(tagsData) }

    /// All, then every tag in use, most-used first.
    private var chips: [String] { RecipeTags.chips(recipes.map { tagsByRecipe[$0.id] ?? [] }) }

    /// The search text AND the chip. Search does not read tags.
    private var shown: [Recipe] {
        AddAllToList.shown(recipes, query: query, chip: RecipeTags.selection(after: tag, chips: chips),
                           tags: tagsByRecipe)
    }

    /// Six actions: one, two, three or six across -- never four over two or
    /// five over one.
    private var actionColumns: Int {
        let fit = AdaptiveLayout.columns(for: contentWidth, minWidth: 220, maxColumns: 6)
        return fit == 4 || fit == 5 ? 3 : fit
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                AdaptiveGrid(columns: actionColumns) {
                    Button {
                        creatingNew = true
                    } label: {
                        Label("New recipe", systemImage: "plus")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.cardPadding)
                            .liftCardBackground()
                    }
                    .buttonStyle(.plain)

                    // Third, and the only one that needs no typing: 600+
                    // recipes ship in the app. None of the five needs a network.
                    Button {
                        browsingCatalogue = true
                    } label: {
                        Label("Browse the catalog", systemImage: "books.vertical")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.cardPadding)
                            .liftCardBackground()
                    }
                    .buttonStyle(.plain)

                    // Second, not first: typing in a recipe you already cook is
                    // the normal way in. A recipe on the web arrives from
                    // Safari's share sheet; this says how.
                    Button {
                        showingFromSafari = true
                    } label: {
                        Label("Import from Safari", systemImage: "safari")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.cardPadding)
                            .liftCardBackground()
                    }
                    .buttonStyle(.plain)

                    // Safari's share sheet does not reach every browser: Chrome
                    // on iPhone runs the kit's bookmarklet instead, which hands
                    // over the same recipe through `dugcanliftlift://recipe`.
                    Button {
                        showingFromBrowser = true
                    } label: {
                        Label("Send recipes from your browser", systemImage: "bookmark")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.cardPadding)
                            .liftCardBackground()
                    }
                    .buttonStyle(.plain)

                    // Last: Safari reads a page properly wherever one
                    // publishes a recipe, so this is what is left when no page does --
                    // a video caption, an email, a card off the fridge.
                    Button {
                        pasting = true
                    } label: {
                        Label("Paste a recipe", systemImage: "doc.on.clipboard")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.cardPadding)
                            .liftCardBackground()
                    }
                    .buttonStyle(.plain)

                    // A screenshot of a caption or a photo of a cookbook page,
                    // read on the phone into the same box Paste fills.
                    Button {
                        pastingFromPhotos = true
                    } label: {
                        Label(PhotoImport.row, systemImage: "text.viewfinder")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.cardPadding)
                            .liftCardBackground()
                    }
                    .buttonStyle(.plain)
                }

                if recipes.isEmpty {
                    Text("No recipes yet. Add one you already cook — the plan and the shopping list build themselves from here.")
                        .font(Theme.detail)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 4)
                } else {
                    searchField
                        .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)

                    if !chips.isEmpty { chipRow }

                    let matching = shown
                    // A collection is a tag: with a tag chosen, its recipes
                    // as shown can go on the list together.
                    if RecipeTags.selection(after: tag, chips: chips) != nil {
                        Button {
                            addingAll = true
                        } label: {
                            Label(AddAllToList.title, systemImage: "cart.badge.plus")
                                .font(Theme.body.weight(.semibold))
                                .foregroundStyle(Theme.accentText)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(matching.isEmpty)
                        .opacity(matching.isEmpty ? 0.55 : 1)
                    }
                    if matching.isEmpty {
                        Text("No recipes match \u{201C}\(query.trimmingCharacters(in: .whitespacesAndNewlines))\u{201D}.")
                            .font(Theme.detail)
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        AdaptiveGrid(columns: AdaptiveLayout.columns(for: contentWidth, maxColumns: 3)) {
                            ForEach(matching) { recipe in
                                card(recipe)
                            }
                        }
                    }
                }

                // Below the list on purpose: it must not appear in the top of
                // a screenshot. DEBUG only, so it is never in a shipped build.
                #if DEBUG
                Button("Load sample recipes") {
                    CookSampleData.load(into: context)
                }
                .font(Theme.detail)
                .foregroundStyle(Theme.textSecondary.opacity(0.5))
                .buttonStyle(.plain)
                .padding(.top, 24)
                #endif
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
            .adaptivePageWidth()
        }
        .sheet(isPresented: $creatingNew) {
            RecipeEditorView(recipe: nil).liftAppearance()
        }
        .sheet(isPresented: $showingFromSafari) { FromSafariView().liftAppearance() }
        .sheet(isPresented: $showingFromBrowser) { FromBrowserView().liftAppearance() }
        .sheet(isPresented: $browsingCatalogue) {
            RecipeCatalogView().liftAppearance()
        }
        .sheet(isPresented: $pasting) {
            RecipePasteImportView().liftAppearance()
        }
        .sheet(isPresented: $pastingFromPhotos) {
            RecipePasteImportView(startWithPhotos: true).liftAppearance()
        }
        .sheet(item: $editing) { recipe in
            RecipeEditorView(recipe: recipe).liftAppearance()
        }
        .sheet(item: $addingToList) { recipe in
            AddIngredientsView(recipe: recipe).liftAppearance()
        }
        .sheet(isPresented: $addingAll) {
            AddAllToListView(tag: RecipeTags.selection(after: tag, chips: chips) ?? "", recipes: shown)
                .liftAppearance()
        }
        .fullScreenCover(item: $cooking, onDismiss: {
            if let recipe = editAfterCooking {
                editAfterCooking = nil
                editing = recipe
            }
        }) { recipe in
            CookModeView(recipe: recipe) { editAfterCooking = recipe }.liftAppearance()
        }
    }

    /// All, then a chip per tag in use. One at a time; a chip whose last
    /// recipe went falls back to All (`RecipeTags.selection(after:)`).
    private var chipRow: some View {
        let selected = RecipeTags.selection(after: tag, chips: chips)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(TagWords.all, selected: selected == nil) { tag = nil }
                ForEach(chips, id: \.self) { name in
                    chip(name, selected: selected?.lowercased() == name.lowercased()) { tag = name }
                }
            }
            .padding(.vertical, 2)
        }
        .onChange(of: chips) { _, now in tag = RecipeTags.selection(after: tag, chips: now) }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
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

    /// The search field over the list. A `TextField` rather than
    /// `.searchable`, which needs a navigation bar Cook does not have.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            TextField("Search your recipes", text: $query)
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minWidth: 30, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 10)
        .liftCardBackground()
    }

    /// The card opens the editor; its menu, beside it rather than inside the
    /// button, holds "Add ingredients to the list", Share and Print. The same
    /// three are on a long press.
    private func card(_ recipe: Recipe) -> some View {
        Button { editing = recipe } label: { row(recipe) }
            .buttonStyle(.plain)
            .contextMenu { cardActions(recipe) }
            .overlay(alignment: .topTrailing) {
                Menu {
                    cardActions(recipe)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .scaledFont(size: 20)
                        .foregroundStyle(Theme.accentText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(recipe.name)")
                .padding(.top, 2)
                .padding(.trailing, 2)
            }
    }

    @ViewBuilder
    private func cardActions(_ recipe: Recipe) -> some View {
        Button {
            cooking = recipe
        } label: {
            Label(CookModeWords.cook, systemImage: "frying.pan")
        }
        Button {
            addingToList = recipe
        } label: {
            Label(ShoppingWords.addIngredients, systemImage: "cart.badge.plus")
        }
        RecipeTextActions(recipe: recipe)
        // A copy to make a variation: saved at once, its editor open on the
        // copy. Cancel there keeps it; Delete removes it.
        Button {
            editing = RecipeDuplication.duplicate(recipe, among: recipes, in: context,
                                                  tags: RecipeTagStore(defaults: .standard))
        } label: {
            Label(RecipeDuplication.duplicate, systemImage: "plus.square.on.square")
        }
        .accessibilityLabel(RecipeDuplication.accessibilityName(recipe.name))
    }

    private func row(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(recipe.name)
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.accentText)
                Spacer()
                Text(CookFormat.servingsLabel(recipe.servings))
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
            }
            // Room for the menu laid over the card's corner.
            .padding(.trailing, 34)

            if let nutrition = recipe.nutritionPerServing {
                HStack(spacing: 10) {
                    Text("\(Int(nutrition.calories)) kcal")
                    Text("P \(Int(nutrition.proteinG))")
                    Text("C \(Int(nutrition.carbsG))")
                    Text("F \(Int(nutrition.fatG))")
                    if recipe.nutritionIsEstimated {
                        // accentMuted is a fill colour; as text it was
                        // under 2:1 in both appearances.
                        Text("estimated")
                            .foregroundStyle(Theme.accentText)
                    }
                }
                .font(Theme.detail)
                .foregroundStyle(Theme.textSecondary)
            } else {
                // Deliberately not "0 kcal". An unknown that renders as zero
                // becomes a zero-calorie dinner in someone's day total.
                Text("Macros not set")
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
            }

            let count = recipe.ingredients?.count ?? 0
            if count > 0 {
                Text("\(count) ingredients")
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .liftCardBackground()
    }
}

/// Share and Print for one recipe, both from the kit's `RecipeText`, so the
/// two cannot say different things and every Cook build sends the same words.
struct RecipeTextActions: View {
    let recipe: Recipe

    var body: some View {
        let text = RecipeText.text(for: recipe)
        ShareLink(item: text) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        Button {
            TextPrinting.present(title: recipe.name, text: text)
        } label: {
            Label("Print", systemImage: "printer")
        }
    }
}

// MARK: - Plan

struct MealPlanView: View {
    @Environment(\.modelContext) private var context

    @Query(sort: \PlannedMeal.plannedFor) private var planned: [PlannedMeal]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]

    @State private var picking: (day: Date, meal: MealType)?
    /// Fill my week's sheet.
    @State private var filling = false
    /// The meal the Move sheet is moving.
    @State private var moving: PlannedMeal?
    /// The slot a dragged meal is over, outlined in the accent.
    @State private var dropTarget: String?
    @Environment(\.pageWidth) private var pageWidth

    // The goal Home and the food log read. Until `goalIsSet` these hold
    // placeholders, which `PlanDayLines.goal` never passes on.
    @AppStorage("goalCalories") private var goalCalories = 1748.0
    @AppStorage("goalProtein") private var goalProtein = 160.0
    @AppStorage("goalCarbs") private var goalCarbs = 167.0
    @AppStorage("goalFat") private var goalFat = 49.0
    @AppStorage("goalIsSet") private var goalIsSet = false

    private var goal: PlanDayTotals.Figures? {
        PlanDayLines.goal(isSet: goalIsSet, calories: goalCalories, protein: goalProtein,
                          carbs: goalCarbs, fat: goalFat)
    }

    private var contentWidth: CGFloat { AdaptiveLayout.contentWidth(forPage: pageWidth) }

    /// The week as seven columns, Monday-to-Sunday style, once each day can
    /// be about 130pt wide. Coach lays a plan week out the same way.
    private var showsWeekColumns: Bool { contentWidth >= AdaptiveLayout.weekColumnsMinWidth }

    /// Today plus six. A plan is a week you are shopping for, not a calendar.
    private var week: [Date] {
        let start = Calendar.current.startOfDay(for: .now)
        return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if recipes.isEmpty {
                    Text("Add a recipe first — the plan is built from them.")
                        .font(Theme.detail)
                        .foregroundStyle(Theme.textSecondary)
                }

                fillButton

                if showsWeekColumns {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(week, id: \.self) { day in
                            dayColumn(day)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .liftCardBackground()
                        }
                    }
                    // Every day's card as tall as the fullest day's.
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    AdaptiveGrid(columns: AdaptiveLayout.columns(for: contentWidth), spacing: 18) {
                        ForEach(week, id: \.self) { day in
                            daySection(day)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
            .adaptivePageWidth()
        }
        .sheet(item: Binding(
            get: { picking.map { PickerTarget(day: $0.day, meal: $0.meal) } },
            set: { if $0 == nil { picking = nil } }
        )) { target in
            RecipePickerView(recipes: recipes) { recipe, servings, amountGrams in
                add(recipe, servings: servings, amountGrams: amountGrams, to: target.day, meal: target.meal)
                picking = nil
            }
            .liftAppearance()
        }
        .sheet(isPresented: $filling) {
            FillWeekView(days: week, goal: goal).liftAppearance()
        }
        .sheet(item: $moving) { meal in
            MoveMealSheet(recipeName: meal.recipeName, dayKey: meal.dayKey, mealType: meal.mealType,
                          days: week) { day, type in
                move(meal, to: day, mealType: type)
            }
            .liftAppearance()
        }
    }

    /// "Fill my week", or the same button off with the one line that says why.
    private var fillButton: some View {
        let unavailable = FillWeekInput.unavailable(goal: goal, recipes: recipes)
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                filling = true
            } label: {
                Label(FillWeekWords.fillMyWeek, systemImage: "calendar.badge.plus")
                    .font(Theme.body.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.cardPadding)
                    .liftCardBackground()
            }
            .buttonStyle(.plain)
            .disabled(unavailable != nil)
            .opacity(unavailable == nil ? 1 : 0.55)

            if let unavailable {
                Text(unavailable.line)
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)
    }

    private static func slotID(_ day: Date, _ meal: MealType) -> String {
        "\(DayKey.make(from: day))-\(meal.rawValue)"
    }

    /// Every slot of every shown day takes a dragged meal. A slot already
    /// holding meals takes it beside them; its own slot changes nothing.
    private func dropSlot(_ day: Date, _ meal: MealType) -> some ViewModifier {
        DropSlot(id: Self.slotID(day, meal), target: $dropTarget) { ids in
            guard let id = ids.first, let dragged = planned.first(where: { $0.id == id }) else { return false }
            return move(dragged, to: day, mealType: meal)
        }
    }

    private struct PickerTarget: Identifiable {
        let day: Date
        let meal: MealType
        var id: String { "\(DayKey.make(from: day))-\(meal.rawValue)" }
    }

    private func daySection(_ day: Date) -> some View {
        let key = DayKey.make(from: day)
        let forDay = planned.filter { $0.dayKey == key }

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(CookFormat.dayLabel(day))
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.accentText)
                dayTotals(key)
            }

            ForEach(MealType.allCases) { meal in
                let meals = forDay.filter { $0.mealType == meal }
                HStack(alignment: .top, spacing: 10) {
                    Text(meal.displayName)
                        .font(Theme.detail)
                        .foregroundStyle(Theme.textSecondary)
                        // Shrinks rather than hyphenates ("Refrigerio").
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 66, alignment: .leading)

                    if meals.isEmpty {
                        Button {
                            picking = (day: day, meal: meal)
                        } label: {
                            Text("Add")
                                .font(Theme.detail)
                                .foregroundStyle(Theme.accentText)
                                .frame(minWidth: 44, minHeight: 44, alignment: .topLeading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(meal.displayName.lowercased()) for \(CookFormat.dayLabel(day))")
                        Spacer()
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(meals) { plannedMeal in
                                plannedRow(plannedMeal)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .modifier(dropSlot(day, meal))
            }
        }
        .padding(Theme.cardPadding)
        .liftCardBackground()
    }

    /// One day as a narrow column: each meal's name above its recipes rather
    /// than beside them, because a seventh of the page has no room for the
    /// 66pt label column `daySection` uses. Same rows, same Add.
    private func dayColumn(_ day: Date) -> some View {
        let key = DayKey.make(from: day)
        let forDay = planned.filter { $0.dayKey == key }

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(CookFormat.dayLabel(day))
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                dayTotals(key)
            }

            ForEach(MealType.allCases) { meal in
                let meals = forDay.filter { $0.mealType == meal }
                VStack(alignment: .leading, spacing: 4) {
                    Text(meal.displayName)
                        .font(Theme.detail)
                        .foregroundStyle(Theme.textSecondary)

                    if meals.isEmpty {
                        Button {
                            picking = (day: day, meal: meal)
                        } label: {
                            Text("Add")
                                .font(Theme.detail)
                                .foregroundStyle(Theme.accentText)
                                .frame(minWidth: 44, minHeight: 44, alignment: .topLeading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(meal.displayName.lowercased()) for \(CookFormat.dayLabel(day))")
                    } else {
                        ForEach(meals) { plannedMeal in
                            plannedRow(plannedMeal, inColumn: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(dropSlot(day, meal))
            }
        }
        .padding(12)
    }

    /// The day's calories and macros (`PlanDayLines`), or nothing when no
    /// meal that day has nutrition. Secondary text, and wrapped rather than
    /// truncated: a cut-off number would read as a different number.
    @ViewBuilder
    private func dayTotals(_ key: String) -> some View {
        let lines = PlanDayLines.lines(planned, dayKey: key, goal: goal)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(Theme.detail)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Remove is a trailing "x" glyph, matching how FoodView already deletes a
    /// logged entry. Spelling it out cost more width than the column has: an
    /// earlier version wrapped it mid-word, and the fixes for that either blew
    /// the card past the page margin or truncated "Logged" to "Log...". The
    /// glyph has a 44pt target and a spoken name, and the remove can be undone.
    ///
    /// In a day column (`inColumn`) Move and Remove get their own line under
    /// the meal, Move first: beside the name, two 44pt targets left a seventh
    /// of the page a few letters a line ("Pean / ut / But- / ter"). The phone
    /// row keeps them beside the name, where there is room.
    @ViewBuilder
    private func plannedRow(_ meal: PlannedMeal, inColumn: Bool = false) -> some View {
        if inColumn {
            VStack(alignment: .leading, spacing: 0) {
                mealDetails(meal)
                HStack(spacing: 0) {
                    // A logged meal is in the food log on its day: no Move, no drag.
                    if PlanMove.canMove(meal) {
                        MoveGlyphButton(recipeName: meal.recipeName) { moving = meal }
                            .padding(.leading, -12)
                    }
                    Spacer(minLength: 0)
                    DeleteGlyphButton(accessibilityName: meal.recipeName) {
                        remove(meal)
                    }
                    .padding(.trailing, -12)
                }
            }
            .modifier(MealDragSource(meal: meal))
        } else {
            HStack(alignment: .top, spacing: 8) {
                mealDetails(meal)

                Spacer(minLength: 4)

                // A logged meal is in the food log on its day: no Move, no drag.
                if PlanMove.canMove(meal) {
                    MoveGlyphButton(recipeName: meal.recipeName) { moving = meal }
                        .padding(.top, -12)
                        .padding(.trailing, -12)
                }

                DeleteGlyphButton(accessibilityName: meal.recipeName) {
                    remove(meal)
                }
                .padding(.trailing, -12)
                .padding(.top, -12)
            }
            .modifier(MealDragSource(meal: meal))
        }
    }

    /// The meal's name, its calories, and Log it or Logged.
    private func mealDetails(_ meal: PlannedMeal) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(meal.recipeName)
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)

            // scaledNutrition, not the raw snapshot: the snapshot is per
            // serving, and this row is a whole meal.
            if let nutrition = meal.scaledNutrition {
                Text("\(Int(nutrition.calories)) kcal")
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
            }

            if meal.isLogged {
                Label("Logged", systemImage: "checkmark")
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
            } else if meal.snapshotNutrition != nil {
                Button("Log it") { log(meal) }
                    .font(Theme.detail.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .buttonStyle(.plain)
            }
        }
    }

    /// The one place a move happens, from the sheet or a drop: `PlanMove`, a
    /// save, and "Moved Turkey chili to Tuesday, dinner." spoken.
    @discardableResult
    private func move(_ meal: PlannedMeal, to day: Date, mealType: MealType) -> Bool {
        let name = meal.recipeName
        guard PlanMove.move(meal, to: day, mealType: mealType) else { return false }
        try? context.save()
        AccessibilityNotification.Announcement(
            PlanMove.announcement(name, dayLabel: CookFormat.dayLabel(day), mealType: mealType)).post()
        return true
    }

    private func add(_ recipe: Recipe, servings: Double, amountGrams: Double?, to day: Date, meal: MealType) {
        // Plan at midday, not midnight — a meal planned for "Tuesday" that
        // lands at 00:00 reads as Monday night in a log sorted by time.
        let at = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        context.insert(PlannedMeal(recipe: recipe, mealType: meal, plannedFor: at, servings: servings, amountGrams: amountGrams))
        try? context.save()
    }

    /// One tap, then a few seconds to Undo, like a food entry. The log entry
    /// a planned meal may already have written is a separate FoodEntry and
    /// is not touched either way.
    private func remove(_ meal: PlannedMeal) {
        let snapshot = PlannedMealSnapshot(meal)
        context.delete(meal)
        try? context.save()
        UndoToastCenter.shared.show(String(localized: "Removed \(snapshot.recipeName)")) { [context] in
            context.insert(snapshot.restore())
            try? context.save()
        }
    }

    /// Writes the log entry, then records that it happened.
    ///
    /// The order matters: `loggedFoodEntryID` is the only thing stopping a
    /// second tap logging the same dinner twice, so it is set from the entry
    /// that actually exists rather than optimistically beforehand.
    private func log(_ meal: PlannedMeal) {
        guard !meal.isLogged, let entry = meal.makeFoodEntry() else { return }
        context.insert(entry)
        meal.loggedFoodEntryID = entry.id
        try? context.save()
        WidgetCenter.shared.reloadAllTimelines()
        WatchSyncReceiver.shared?.pushRecentFoodsSnapshot()
    }
}

/// Every stored field of a removed `PlannedMeal`, so Undo can put it back.
/// Not rebuilt from the recipe: the recipe may have changed or gone, and a
/// planned meal keeps its own snapshot exactly so it never depends on it.
private struct PlannedMealSnapshot {
    let id: UUID
    let dayKey: String
    let plannedFor: Date
    let mealType: MealType
    let recipeID: UUID
    let servings: Double
    let recipeName: String
    let snapshotNutrition: NutritionFacts?
    let amountGrams: Double?
    let snapshotNutritionPerGram: NutritionFacts?
    let loggedFoodEntryID: UUID?

    init(_ meal: PlannedMeal) {
        id = meal.id
        dayKey = meal.dayKey
        plannedFor = meal.plannedFor
        mealType = meal.mealType
        recipeID = meal.recipeID
        servings = meal.servings
        recipeName = meal.recipeName
        snapshotNutrition = meal.snapshotNutrition
        amountGrams = meal.amountGrams
        snapshotNutritionPerGram = meal.snapshotNutritionPerGram
        loggedFoodEntryID = meal.loggedFoodEntryID
    }

    func restore() -> PlannedMeal {
        // PlannedMeal's only initialiser takes a Recipe; a stand-in that is
        // never inserted supplies it, and every field is then overwritten.
        let meal = PlannedMeal(recipe: Recipe(name: recipeName), mealType: mealType,
                               plannedFor: plannedFor, servings: servings)
        meal.id = id
        meal.dayKey = dayKey
        meal.recipeID = recipeID
        meal.snapshotNutrition = snapshotNutrition
        meal.amountGrams = amountGrams
        meal.snapshotNutritionPerGram = snapshotNutritionPerGram
        meal.loggedFoodEntryID = loggedFoodEntryID
        return meal
    }
}

// MARK: - Recipe picker

struct RecipePickerView: View {
    let recipes: [Recipe]
    let onPick: (Recipe, Double, Double?) -> Void  // recipe, servings, amountGrams

    @Environment(\.dismiss) private var dismiss
    @AppStorage("servingUnit") private var servingUnitRaw = ServingUnit.grams.rawValue

    @State private var servings: Double = 1
    @State private var amountText = ""
    @State private var selected: Recipe?

    private var servingUnit: ServingUnit { ServingUnit(rawValue: servingUnitRaw) ?? .grams }

    var body: some View {
        NavigationStack {
            // Gated on `nutritionPerGram`, not `totalWeightGrams` alone: a
            // recipe can have a total weight set but no macros ever entered,
            // in which case there is no per-gram nutrition to scale by and
            // the legacy servings path is the only one that can work.
            if let selected, selected.nutritionPerGram != nil {
                gramEntry(for: selected)
            } else {
                recipeList
            }
        }
    }

    private var recipeList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                HStack {
                    Text("Servings")
                        .font(Theme.body)
                    Spacer()
                    Stepper(
                        value: $servings,
                        in: 0.5...12,
                        step: 0.5
                    ) {
                        Text(CookFormat.servingsLabel(servings))
                            .font(Theme.body)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .fixedSize()
                }
                .padding(Theme.cardPadding)
                .liftCardBackground()

                ForEach(recipes) { recipe in
                    Button {
                        if recipe.nutritionPerGram != nil {
                            selected = recipe
                        } else {
                            onPick(recipe, servings, nil)
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Text(recipe.name)
                                .font(Theme.body)
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if let nutrition = recipe.nutritionPerServing {
                                Text("\(Int(nutrition.calories * servings)) kcal")
                                    .font(Theme.detail)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .padding(Theme.cardPadding)
                        .liftCardBackground()
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .readableContentWidth()
        }
        .liftScreen()
        .background(Theme.background)
        .navigationTitle("Pick a recipe")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    // MARK: Gram entry

    /// Mirrors `FoodSearchView.amountEntry(for:)`: an amount typed in the
    /// person's preferred `ServingUnit`, converted to grams via
    /// `ServingUnit.toGrams(_:)` before it ever reaches `onPick`/`PlannedMeal`.
    private func gramEntry(for recipe: Recipe) -> some View {
        let enteredAmount = Double(amountText)
        let grams = enteredAmount.map { servingUnit.toGrams($0) }
        let preview = grams.flatMap { recipe.nutritionPerGram?.scaled(by: $0) }

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(recipe.name)
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.accentText)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Amount")
                        .font(Theme.sectionLabel)
                        .foregroundStyle(Theme.accentText)

                    HStack {
                        TextField("0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(Theme.body)
                            .foregroundStyle(Theme.textPrimary)
                        Text(servingUnit.abbreviation)
                            .font(Theme.body)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(Theme.cardPadding)
                    .background(Theme.background, in: .rect(cornerRadius: Theme.chipRadius))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.cardPadding)
                .liftCardBackground()

                if let preview {
                    previewCard(preview)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .readableContentWidth()
        }
        .liftScreen()
        .keyboardDoneButton()
        .background(Theme.background)
        .navigationTitle(recipe.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Back") {
                    selected = nil
                    amountText = ""
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Log") {
                    guard let enteredAmount, enteredAmount > 0 else { return }
                    onPick(recipe, servings, servingUnit.toGrams(enteredAmount))
                    dismiss()
                }
                .disabled(!(enteredAmount.map { $0 > 0 } ?? false))
            }
        }
    }

    private func previewCard(_ nutrition: NutritionFacts) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(Int(nutrition.calories)) kcal")
                .font(Theme.figure)
                .foregroundStyle(Theme.textPrimary)
            HStack(spacing: 10) {
                Text("P \(Int(nutrition.proteinG))")
                Text("C \(Int(nutrition.carbsG))")
                Text("F \(Int(nutrition.fatG))")
                if let fiber = nutrition.fiberG {
                    Text("Fib \(Int(fiber))")
                }
            }
            .font(Theme.detail)
            .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .liftCardBackground()
    }
}

