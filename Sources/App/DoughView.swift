import SwiftUI
import SwiftData
import LiftCore

/// COOK › Dough: baker's percentages from a piece count and a piece weight.
///
/// The maths, the rounding and every word on the table are the kit's
/// (`DoughFormula`), pinned by `dough-cases.json`, so this screen says what LIFT
/// web, LIFT Android and every Coach build say for the same dough. Which input
/// changes which is `DoughCalculator`, a value type with no view in it.
///
/// It never touches the plan. Save as recipe makes an ordinary recipe and
/// hands it to `onSaved`, which opens the editor so the flour can be costed.
struct DoughView: View {

    let onSaved: (Recipe) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.pageWidth) private var pageWidth
    @AppStorage(DoughUnit.preferenceKey) private var unitRaw = DoughUnit.grams.rawValue

    @State private var calculator = DoughCalculator()
    @State private var showingPercents = false
    @State private var saveFailed = false

    /// Field text is the person's while they type in it, and the calculator's
    /// otherwise: rewriting a field mid-word would move the caret and undo
    /// what they typed, and leaving a field shows what it was read as (a
    /// blank percentage comes back "0").
    @State private var weightText = ""
    @State private var percentTexts: [DoughPercentField: String] = [:]
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case weight
        case percent(DoughPercentField)
    }

    private var unit: DoughUnit { DoughUnit(preference: unitRaw) }
    private var contentWidth: CGFloat { AdaptiveLayout.contentWidth(forPage: pageWidth) }

    var body: some View {
        ScrollView {
            AdaptiveColumns(columns: AdaptiveLayout.columns(for: contentWidth)) {
                inputs
                result
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
            .adaptivePageWidth()
        }
        .keyboardDoneButton()
        .onAppear { syncFields() }
        .onChange(of: calculator) { syncFields() }
        // Always rewritten, even mid-typing: a number left as typed under a
        // new unit would be a relabel, the one thing a unit switch must not do.
        .onChange(of: unitRaw) {
            focus = nil
            syncFields(rewritingWeight: true)
        }
        .onChange(of: focus) { syncFields() }
        .alert("The recipe could not be saved.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: - Inputs

    private var inputs: some View {
        VStack(alignment: .leading, spacing: 14) {
            row(String(localized: "Style")) {
                Picker("Style", selection: Binding(
                    get: { calculator.style.id },
                    set: { id in DoughStyles.style(id: id).map { calculator.pick(style: $0) } })) {
                    ForEach(DoughStyles.all) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Theme.accentText)
                // One line: a menu label that wraps ("Instant / dry yeast")
                // reads as two choices.
                .fixedSize()
            }

            row(String(localized: "Pieces")) {
                Stepper(value: Binding(get: { calculator.pieces }, set: { calculator.setPieces($0) }),
                        in: DoughCalculator.pieceRange) {
                    Text("\(calculator.pieces)")
                        .font(Theme.body.monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                }
                .fixedSize()
                .accessibilityValue("\(calculator.pieces)")
            }

            // Pan and loaf have no diameter to offer: their piece weight is
            // a tin's worth, typed or left at the style's.
            if calculator.style.isPizza {
                VStack(alignment: .leading, spacing: 8) {
                    label(String(localized: "Diameter"))
                    Picker("Diameter", selection: Binding(
                        get: { calculator.diameter },
                        set: { if let d = $0 { calculator.pick(diameter: d) } })) {
                        ForEach(DoughStyles.diameters, id: \.self) { Text("\($0) in").tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                label(String(localized: "Piece weight"))
                HStack(spacing: 10) {
                    HStack {
                        TextField("0", text: Binding(
                            get: { weightText },
                            set: { text in
                                weightText = text
                                calculator.typePieceWeight(text, unit: unit)
                            }))
                            .keyboardType(.decimalPad)
                            .focused($focus, equals: .weight)
                            .font(Theme.body)
                            .foregroundStyle(Theme.textPrimary)
                            .accessibilityLabel(unit == .grams ? "Piece weight in grams" : "Piece weight in ounces")

                        Text(unit.rawValue)
                            .font(Theme.body)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Theme.background, in: .rect(cornerRadius: Theme.chipRadius))

                    // The recipe editor's own preference, so a dough saved in
                    // ounces opens in an editor that weighs in ounces.
                    Picker("Unit", selection: $unitRaw) {
                        Text("g").tag(DoughUnit.grams.rawValue)
                        Text("oz").tag(DoughUnit.ounces.rawValue)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityLabel("Weigh in")
                }
            }

            row(String(localized: "Yeast")) {
                Picker("Yeast", selection: Binding(
                    get: { calculator.yeastType }, set: { calculator.pick(yeastType: $0) })) {
                    ForEach(DoughYeastType.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Theme.accentText)
                .fixedSize()
            }

            row(String(localized: "Fermentation")) {
                Picker("Fermentation", selection: Binding(
                    get: { calculator.fermentation }, set: { calculator.pick(fermentation: $0) })) {
                    ForEach(DoughFermentation.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Theme.accentText)
                .fixedSize()
            }

            percents
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .liftCardBackground()
    }

    /// "Edit percentages", collapsed: the style's figures are the usual
    /// answer, and five more fields would push the table off a phone screen.
    private var percents: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showingPercents.toggle() }
            } label: {
                HStack {
                    Text("Edit percentages")
                        .font(Theme.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.textSecondary)
                        .rotationEffect(.degrees(showingPercents ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showingPercents ? "Expanded" : "Collapsed")

            if showingPercents {
                Text("Of the flour's weight. A blank field counts as 0.")
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)

                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        percentField(.hydration)
                        percentField(.salt)
                    }
                    GridRow {
                        percentField(.yeast)
                        percentField(.oil)
                    }
                    GridRow {
                        percentField(.sugar)
                        Color.clear.frame(height: 1)
                    }
                }

                if calculator.hasEditedPercents {
                    Button("Use the style's percentages") {
                        focus = nil
                        calculator.useStylePercents()
                    }
                    .font(Theme.body)
                    .foregroundStyle(Theme.accentText)
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func percentField(_ field: DoughPercentField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(field.label)
                .font(Theme.detail)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            TextField("0", text: Binding(
                get: { percentTexts[field] ?? "" },
                set: { text in
                    percentTexts[field] = text
                    calculator.typePercent(text, for: field)
                }))
                .keyboardType(.decimalPad)
                .focused($focus, equals: .percent(field))
                .font(Theme.body)
                .foregroundStyle(Theme.textPrimary)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.background, in: .rect(cornerRadius: Theme.chipRadius))
                .accessibilityLabel(field.label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Result

    private var result: some View {
        let input = calculator.input
        let text = DoughFormula.text(input, unit: unit)

        return VStack(alignment: .leading, spacing: 14) {
            Text(DoughFormula.summary(input, unit: unit))
                .font(Theme.cardTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Ingredient")
                    Text("Amount").gridColumnAlignment(.trailing)
                    Text("Baker's %").gridColumnAlignment(.trailing)
                }
                .font(Theme.detail)
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)

                Divider().overlay(Theme.hairline)

                ForEach(DoughFormula.rows(input), id: \.name) { row in
                    let amount = DoughFormula.amountText(row.grams, unit: unit, isYeast: row.isYeast)
                    let percent = DoughFormula.percentText(row.percent, isYeast: row.isYeast)
                    GridRow {
                        Text(row.name)
                            .foregroundStyle(Theme.textPrimary)
                        Text(amount)
                            .monospacedDigit()
                            .foregroundStyle(Theme.textPrimary)
                        Text(percent)
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .font(Theme.body)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.name), \(amount), \(percent)")
                }
            }

            Text(input.fermentation.line)
                .font(Theme.detail)
                .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 10) {
                ShareLink(item: text) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    TextPrinting.present(title: DoughFormula.recipeTitle(input, unit: unit), text: text)
                } label: {
                    Label("Print", systemImage: "printer")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .tint(Theme.accentText)
            .foregroundStyle(Theme.accentText)
            .scaledFont(size: 15, weight: .semibold)

            Button(action: save) {
                Text("Save as recipe")
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .liftCardBackground()
    }

    // MARK: - Pieces

    private func label(_ text: String) -> some View {
        Text(text)
            .font(Theme.sectionLabel)
            .foregroundStyle(Theme.accentText)
    }

    private func row<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            // Whole, so a long picker ("Levadura seca instantánea") cannot
            // break the word beside it.
            label(title).fixedSize()
            Spacer(minLength: 0)
            control()
        }
        .frame(minHeight: 44)
    }

    /// Writes each field the person is not in from the calculator.
    private func syncFields(rewritingWeight: Bool = false) {
        if rewritingWeight || focus != .weight {
            weightText = RecipeWeightField.text(grams: calculator.pieceGrams, unit: unit)
        }
        let percents = calculator.input.effectivePercents
        for field in DoughPercentField.allCases where focus != .percent(field) {
            percentTexts[field] = DoughCalculator.fieldText(percents[keyPath: field.keyPath])
        }
    }

    private func save() {
        focus = nil
        do {
            onSaved(try DoughSave.recipe(from: calculator.input, unit: unit, context: context))
        } catch {
            saveFailed = true
        }
    }
}
