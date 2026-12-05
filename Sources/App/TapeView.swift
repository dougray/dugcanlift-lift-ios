import SwiftUI
import SwiftData
import Charts
import LiftCore

/// Tape measurements: the rules the screen follows, with no view in them
/// (LIFT superproject spec `2026-12-02-train-from-alpha-progression-design.md`,
/// item 25).
///
/// Stored as `TapeMeasurement` rows in centimeters, one per day and site.
/// Shown in inches for a pound reader and in centimeters, one decimal, for a
/// kilogram reader. **Shown, never graded**: no goal line, no color, no
/// "lost".
enum TapeRules {
    static let footer = String(localized: "Measure the same way each time: relaxed, tape level, not pulled tight.")
    /// LIFT web's words over the fields, in the reader's unit.
    static func todayLine(_ unit: WeightUnit) -> String {
        unit == .pounds
            ? String(localized: "Today, in inches. Leave a site blank if you didn't measure it.")
            : String(localized: "Today, in centimeters. Leave a site blank if you didn't measure it.")
    }
    static let oneReading = String(localized: "One reading in the last 90 days. A line needs two.")

    /// What a site's field shows and takes: inches for a pound reader,
    /// centimeters for a kilogram one.
    static func unitLabel(_ unit: WeightUnit) -> String { unit == .pounds ? "in" : "cm" }

    /// A reading as the reader's unit shows it: inches to 0.01 by the kit's
    /// rule, or centimeters to one decimal. The number only.
    static func number(centimeters: Double, unit: WeightUnit) -> Double {
        switch unit {
        case .pounds: TapeSite.inches(centimeters: centimeters)
        case .kilograms: (centimeters * 10).rounded() / 10
        }
    }

    /// "32.5 in" or "82.6 cm".
    static func text(centimeters: Double, unit: WeightUnit) -> String {
        "\(PlateMath.text(number(centimeters: centimeters, unit: unit))) \(unitLabel(unit))"
    }

    /// A typed value in the reader's unit, as centimeters to store. Blank or
    /// junk, zero or less, is not measured.
    static func centimeters(typed value: Double?, unit: WeightUnit) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return unit == .pounds ? TapeSite.centimeters(inches: value) : value
    }

    struct Latest: Equatable {
        let site: TapeSite
        let centimeters: Double
        let dayKey: String
    }

    /// Each measured site's newest reading, in site order.
    static func latest(_ rows: [TapeMeasurement]) -> [Latest] {
        TapeSite.allCases.compactMap { site in
            rows.filter { $0.tapeSite == site && $0.centimeters > 0 }
                .max { ($0.dayKey, $0.recordedAt) < ($1.dayKey, $1.recordedAt) }
                .map { Latest(site: site, centimeters: $0.centimeters, dayKey: $0.dayKey) }
        }
    }

    /// One site's readings from `fromDay` on, oldest first, one a day.
    static func points(_ rows: [TapeMeasurement], site: TapeSite, fromDay: String) -> [(dayKey: String, centimeters: Double)] {
        var byDay: [String: TapeMeasurement] = [:]
        for row in rows where row.tapeSite == site && row.dayKey >= fromDay && row.centimeters > 0 {
            if let kept = byDay[row.dayKey], kept.recordedAt > row.recordedAt { continue }
            byDay[row.dayKey] = row
        }
        return byDay.keys.sorted().map { ($0, byDay[$0]!.centimeters) }
    }

    /// Saves today's fields: a site with a value replaces today's reading for
    /// it, and a site left blank has no reading today (a field the lifter
    /// cleared takes today's reading away). Other days are never touched.
    @MainActor
    static func save(_ values: [TapeSite: Double], dayKey: String, at now: Date = .now,
                     rows: [TapeMeasurement], in context: ModelContext) {
        let today = rows.filter { $0.dayKey == dayKey }
        for site in TapeSite.allCases {
            let existing = today.filter { $0.tapeSite == site }
            if let centimeters = values[site], centimeters.isFinite, centimeters > 0 {
                if let first = existing.first {
                    first.centimeters = centimeters
                    first.recordedAt = now
                    existing.dropFirst().forEach(context.delete)
                } else {
                    let row = TapeMeasurement(site: site, centimeters: centimeters, recordedAt: now)
                    row.dayKey = dayKey
                    context.insert(row)
                }
            } else {
                existing.forEach(context.delete)
            }
        }
        try? context.save()
    }
}

/// Home → Body weight → Tape: today's fields, then each site's latest reading,
/// and a site's last 90 days as a line when it is tapped.
struct TapeMeasurementsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage("weightUnit") private var unitRaw = WeightUnit.pounds.rawValue
    @Query(sort: \TapeMeasurement.recordedAt) private var rows: [TapeMeasurement]

    @State private var fields: [TapeSite: String] = [:]
    @State private var opened: TapeSite?
    @State private var saved = false

    private var unit: WeightUnit { WeightUnit(rawValue: unitRaw) ?? .pounds }

    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.maximumFractionDigits = 2
        return f
    }()

    private func typed(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return Self.formatter.number(from: trimmed)?.doubleValue
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(TapeSite.allCases, id: \.self) { site in
                        LabeledContent(site.label) {
                            HStack(spacing: 6) {
                                TextField("", text: binding(site), prompt: Text("–"))
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(maxWidth: 90)
                                    .accessibilityLabel(unit == .pounds ? String(localized: "\(site.label), inches") : String(localized: "\(site.label), centimeters"))

                                Text(TapeRules.unitLabel(unit))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    Button(saved ? String(localized: "Saved") : String(localized: "Save"))
 { save() }
                        .disabled(saved)
                } header: {
                    Text(TapeRules.todayLine(unit))
                        .textCase(nil)
                }

                let latest = TapeRules.latest(rows)
                if !latest.isEmpty {
                    Section("Latest") {
                        ForEach(latest, id: \.site) { reading in
                            Button {
                                opened = opened == reading.site ? nil : reading.site
                            } label: {
                                LabeledContent(reading.site.label,
                                               value: "\(TapeRules.text(centimeters: reading.centimeters, unit: unit)) · \(dayLabel(reading.dayKey))")
                                    .foregroundStyle(Theme.textPrimary)
                            }
                            .accessibilityHint(opened == reading.site ? String(localized: "Hides the last 90 days")
                                               : String(localized: "Shows the last 90 days as a line"))
                            if opened == reading.site { chart(reading.site) }
                        }
                    }
                }

                Section {} footer: {
                    Text(TapeRules.footer)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .keyboardDoneButton()
            .navigationTitle("Tape measurements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .onAppear(perform: loadToday)
            .onChange(of: unitRaw) { loadToday() }
        }
    }

    private func binding(_ site: TapeSite) -> Binding<String> {
        Binding(get: { fields[site] ?? "" },
                set: { fields[site] = $0; saved = false })
    }

    private func loadToday() {
        let key = DayKey.today
        var filled: [TapeSite: String] = [:]
        for reading in TapeRules.latest(rows.filter { $0.dayKey == key }) {
            let value = TapeRules.number(centimeters: reading.centimeters, unit: unit)
            filled[reading.site] = Self.formatter.string(from: NSNumber(value: value)) ?? ""
        }
        fields = filled
    }

    private func save() {
        var values: [TapeSite: Double] = [:]
        for site in TapeSite.allCases {
            if let cm = TapeRules.centimeters(typed: fields[site].flatMap(typed), unit: unit) {
                values[site] = cm
            }
        }
        TapeRules.save(values, dayKey: DayKey.today, rows: rows, in: context)
        loadToday()
        saved = true
    }

    private func dayLabel(_ key: String) -> String {
        guard let date = DayKey.date(from: key) else { return key }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func chart(_ site: TapeSite) -> some View {
        let since = Calendar.current.date(byAdding: .day, value: -90, to: .now) ?? .distantPast
        let points = TapeRules.points(rows, site: site, fromDay: DayKey.make(from: since))
        return Group {
            if points.count < 2 {
                Text(TapeRules.oneReading)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                chart(site, points: points)
            }
        }
    }

    private func chart(_ site: TapeSite, points: [(dayKey: String, centimeters: Double)]) -> some View {
        Chart {
            ForEach(points, id: \.dayKey) { point in
                let date = DayKey.date(from: point.dayKey) ?? .now
                let value = TapeRules.number(centimeters: point.centimeters, unit: unit)
                LineMark(x: .value(String(localized: "Day"), date), y: .value(site.label, value))
                    .foregroundStyle(Theme.accent)
                PointMark(x: .value(String(localized: "Day"), date), y: .value(site.label, value))
                    .foregroundStyle(Theme.accent)
                    .symbolSize(18)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 140)
        .accessibilityLabel("\(site.label) over the last 90 days")
    }
}
