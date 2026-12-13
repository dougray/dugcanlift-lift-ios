import SwiftUI
import SwiftData
import LiftCore

/// Create or edit a recipe by hand.
///
/// Ingredients are typed as free text — "2 tbsp olive oil" — and parsed into
/// quantity, unit and item on save. The raw line is always kept: it is what the
/// person checks the parse against, and what the shopping list falls back to
/// when the parse fails. A parser that quietly discards what it could not read
/// is worse than no parser.
struct RecipeEditorView: View {

    let recipe: Recipe?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    /// Grams or ounces for the recipe's weight -- never a volume, because a cup
    /// of oil and a cup of flour are not the same mass. Shared with the Dough
    /// section's piece weight, as Coach and LIFT web share theirs.
    @AppStorage(DoughUnit.preferenceKey) private var weightUnitRaw = DoughUnit.grams.rawValue

    @State private var confirmingDelete = false
    /// Cook mode, on a recipe that is already saved.
    @State private var cooking = false
    @State private var name = ""
    @State private var servings: Double = 1
    @State private var ingredientText = ""
    @State private var stepText = ""
    /// Held here and written on Save only, so Cancel changes nothing.
    @State private var tags: [String] = []
    /// Every recipe's tags, for the suggestions; watched so they stay current.
    @AppStorage(RecipeTagStore.storageKey) private var tagsData = Data()

    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    /// Optional on `NutritionFacts` where the other four are not, so a blank
    /// here stays nil rather than becoming a measured zero: a dish whose
    /// ingredients carry no fibre data must not claim to have none.
    @State private var fiber = ""
    /// Saturated fat, sugar and sodium, under "More nutrients". Tracked, never
    /// targeted; blank stays nil for the same reason fibre does.
    @State private var saturatedFat = ""
    @State private var sugar = ""
    @State private var sodium = ""
    @State private var showingMoreNutrients = false

    /// The dish's weight, held in grams and shown in the preferred unit.
    /// Switching the unit converts through grams and never relabels the number
    /// (`RecipeWeightField`); without that, 1200 g became 1200 oz in Coach.
    @State private var totalWeight = RecipeWeightField(grams: nil, unit: .grams)

    private var isEditing: Bool { recipe != nil }
    private var weightUnit: DoughUnit { DoughUnit(preference: weightUnitRaw) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    field(String(localized: "Name")) {
                        TextField("Overnight oats", text: $name)
                            .textInputAutocapitalization(.sentences)
                    }

                    field(String(localized: "Servings")) {
                        Stepper(value: $servings, in: 1...24, step: 1) {
                            Text(CookFormat.servingsLabel(servings))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }

                    field(
                        String(localized: "Total weight"),
                        hint: String(localized: "Optional. Set this along with macros below to enable gram-based logging when planning this recipe.")
                    ) {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Weigh in", selection: $weightUnitRaw) {
                                Text("Grams").tag(DoughUnit.grams.rawValue)
                                Text("Ounces").tag(DoughUnit.ounces.rawValue)
                            }
                            .pickerStyle(.segmented)
                            .onChange(of: weightUnitRaw) { totalWeight.switchUnit(to: weightUnit) }

                            HStack {
                                TextField("0", text: Binding(
                                    get: { totalWeight.text },
                                    set: { totalWeight.typed($0) }))
                                    .keyboardType(.decimalPad)
                                Text(weightUnit.rawValue)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }

                    field(String(localized: "Ingredients"), hint: String(localized: "One per line, as you'd say them — \"2 tbsp olive oil\".")) {
                        TextEditor(text: $ingredientText)
                            .frame(minHeight: 130)
                            .scrollContentBackground(.hidden)
                    }

                    field(String(localized: "Method"), hint: String(localized: "One step per line. Optional.")) {
                        TextEditor(text: $stepText)
                            .frame(minHeight: 100)
                            .scrollContentBackground(.hidden)
                    }

                    field(TagWords.tags) {
                        TagsField(tags: $tags,
                                  known: RecipeTags.chips(Array(RecipeTagStore.decode(tagsData).values)))
                    }

                    macrosSection

                    if isEditing {
                        Button("Delete recipe", role: .destructive) { confirmingDelete = true }
                            .font(Theme.body)
                            .frame(minHeight: 44)
                            .padding(.top, 4)
                            .confirmationDialog(
                                name.isEmpty ? String(localized: "Delete this recipe?") : String(localized: "Delete \(name)?"),

                                isPresented: $confirmingDelete,
                                titleVisibility: .visible
                            ) {
                                Button("Delete Recipe", role: .destructive) { delete() }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Food already logged from it keeps its numbers. This can't be undone.")
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .readableContentWidth()
            }
            .liftScreen()
            .keyboardDoneButton()
            .background(Theme.background)
            .navigationTitle(isEditing ? "Edit recipe" : "New recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if isEditing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(CookModeWords.cook) { cooking = true }
                    }
                }
            }
            .onAppear(perform: load)
            .fullScreenCover(isPresented: $cooking) {
                // Its Edit only closes it: this editor is already open.
                if let recipe { CookModeView(recipe: recipe) {}.liftAppearance() }
            }
        }
    }

    private var macrosSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Macros per serving")
                .font(Theme.sectionLabel)
                .foregroundStyle(Theme.accentText)

            Text("Leave blank if you don't know them. Blank stays unknown — it will not log as zero.")
                .font(Theme.detail)
                .foregroundStyle(Theme.textSecondary)

            // Calories on its own row, the four gram figures under it. Five
            // across one row crushes each to about 70pt at iPhone width, and
            // "P / C / F" only fits because it says almost nothing -- a person
            // reading their own recipe should not have to decode initials.
            macroField(String(localized: "Calories"), unit: "kcal", text: $calories)

            // Four across while every label fits whole, else two by two
            // ("Carbohidratos (g)" in Spanish).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    gramFields(whole: true)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                          spacing: 10) {
                    gramFields(whole: false)
                }
            }

            moreNutrients
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .liftCardBackground()
    }

    /// Collapsed unless the recipe already has one of the three, so an
    /// imported recipe shows what its page said without a tap.
    private var moreNutrients: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showingMoreNutrients.toggle() }
            } label: {
                HStack {
                    Text("More nutrients")
                        .font(Theme.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.textSecondary)
                        .rotationEffect(.degrees(showingMoreNutrients ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            .accessibilityValue(showingMoreNutrients ? "Expanded" : "Collapsed")

            if showingMoreNutrients {
                Text("Per serving. No goals — blank stays unknown.")
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
                HStack(alignment: .top, spacing: 10) {
                    macroField(String(localized: "Saturated fat"), unit: "g", text: $saturatedFat)
                    macroField(String(localized: "Sugar"), unit: "g", text: $sugar)
                    macroField(String(localized: "Sodium"), unit: "mg", text: $sodium)
                }
            }
        }
    }

    /// The label names the macro and the unit says what the number is in.
    ///
    /// Both are `Text` above the field rather than a placeholder, because a
    /// placeholder vanishes the moment the field has a value -- which is
    /// precisely when someone needs to know which number is fat and which is
    /// fibre.
    @ViewBuilder private func gramFields(whole: Bool) -> some View {
        macroField(String(localized: "Protein"), unit: "g", text: $protein, whole: whole)
        macroField(String(localized: "Carbs"), unit: "g", text: $carbs, whole: whole)
        macroField(String(localized: "Fat"), unit: "g", text: $fat, whole: whole)
        macroField(String(localized: "Fiber"), unit: "g", text: $fiber, whole: whole)
    }

    /// `whole` holds the field to at least its label's full width, which is
    /// how `ViewThatFits` learns that four across would cut one off.
    private func macroField(_ label: String, unit: String, text: Binding<String>,
                            whole: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(label) (\(unit))")
                .font(Theme.detail)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: whole, vertical: false)
            TextField("—", text: text)
                .keyboardType(.decimalPad)
                .font(Theme.body)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.background, in: .rect(cornerRadius: Theme.chipRadius))
        }
    }

    private func field<Content: View>(
        _ label: String,
        hint: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(Theme.sectionLabel)
                .foregroundStyle(Theme.accentText)

            if let hint {
                Text(hint)
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
            }

            content()
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .liftCardBackground()
    }

    // MARK: - Load and save

    private func load() {
        totalWeight = RecipeWeightField(grams: nil, unit: weightUnit)
        guard let recipe else { return }
        name = recipe.name
        servings = recipe.servings
        ingredientText = (recipe.ingredients ?? [])
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.rawText)
            .joined(separator: "\n")
        stepText = recipe.steps.joined(separator: "\n")
        tags = tagStore.tags(for: recipe.id)

        totalWeight = RecipeWeightField(grams: recipe.totalWeightGrams, unit: weightUnit)

        if let nutrition = recipe.nutritionPerServing {
            calories = CookFormat.trimmed(nutrition.calories)
            protein = CookFormat.trimmed(nutrition.proteinG)
            carbs = CookFormat.trimmed(nutrition.carbsG)
            fat = CookFormat.trimmed(nutrition.fatG)
            fiber = nutrition.fiberG.map(CookFormat.trimmed) ?? ""
            saturatedFat = nutrition.saturatedFatG.map(CookFormat.trimmed) ?? ""
            sugar = nutrition.sugarG.map(CookFormat.trimmed) ?? ""
            sodium = nutrition.sodiumMg.map(CookFormat.trimmed) ?? ""
            showingMoreNutrients = nutrition.saturatedFatG != nil || nutrition.sugarG != nil
                || nutrition.sodiumMg != nil
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return }

        let target = recipe ?? {
            let fresh = Recipe(name: trimmedName, servings: servings)
            context.insert(fresh)
            return fresh
        }()

        target.name = trimmedName
        target.servings = servings
        target.steps = lines(from: stepText)
        target.nutritionPerServing = RecipeMacroEntry.entered(
            calories: calories, protein: protein, carbs: carbs, fat: fat, fiber: fiber,
            saturatedFat: saturatedFat, sugar: sugar, sodium: sodium)

        // Blank, zero or unparseable stays nil -- a recipe without a total
        // weight keeps using the servings-based path, and zero is "not
        // weighed", never a dish that weighs nothing. Otherwise the grams the
        // field holds, which are the loaded grams exactly unless retyped.
        target.totalWeightGrams = totalWeight.grams

        // Replace rather than diff. Ingredients have no identity the user can
        // see — they typed a block of text — so matching old rows to new lines
        // would be guesswork.
        for existing in target.ingredients ?? [] { context.delete(existing) }
        target.ingredients = []
        for (index, raw) in lines(from: ingredientText).enumerated() {
            let parsed = IngredientParser.parse(raw, sortOrder: index)
            parsed.recipe = target
            context.insert(parsed)
        }

        try? context.save()
        tagStore.set(tags, for: target.id)
        dismiss()
    }

    /// The recipe's tags go with it, so no orphan entry outlives it.
    private func delete() {
        guard let recipe else { return }
        RecipeDeletion.delete(recipe, in: context, tags: tagStore)
        dismiss()
    }

    private var tagStore: RecipeTagStore { RecipeTagStore(defaults: .standard) }

    private func lines(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
