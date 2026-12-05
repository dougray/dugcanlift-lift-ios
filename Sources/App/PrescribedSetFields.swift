import SwiftUI
import LiftCore

/// One prescribed set in the routine editor (spec item 28): reps, weight,
/// effort (through `Effort`, so RPE or RIR), time and distance. **Blank
/// stays blank**: every field is optional, a cleared field is nil and never
/// 0, and a set with nothing prescribed reads as nothing.
struct PrescribedSetFields: View {
    let set: RoutinePrescribedSet
    let number: Int
    let unit: WeightUnit
    let effort: EffortScale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Set \(number)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            HStack(alignment: .bottom, spacing: 8) {
                field(unit.abbreviation, spoken: unit == .pounds ? String(localized: "Weight, pounds") : String(localized: "Weight, kilograms"),
                      value: Binding(
                        get: { set.targetWeightKg.map { PrescribedSetFields.shown(unit.fromKilograms($0)) } },
                        set: { set.targetWeightKg = PrescribedSetFields.positive($0).map(unit.toKilograms) }),
                      decimal: true)
                field("reps", spoken: String(localized: "Reps"), value: Binding(
                    get: { set.targetReps.map(Double.init) },
                    set: { set.targetReps = PrescribedSetFields.positive($0).map { Int($0.rounded()) } }),
                      decimal: false)
                field(Effort.label(effort), spoken: effort == .rir ? String(localized: "RIR, reps in reserve") : "RPE",
                      value: Binding(
                        get: { EffortSetting.fieldValue(rpe: set.targetRPE, scale: effort) },
                        set: { set.targetRPE = EffortSetting.rpe(fromField: $0, scale: effort) }),
                      decimal: true)
            }
            HStack(alignment: .bottom, spacing: 8) {
                caption("time") {
                    TextField("mm:ss", text: Binding(
                        get: { set.targetDurationSec.map { SetMetrics.clock($0) } ?? "" },
                        set: { set.targetDurationSec = SetMetrics.parseDuration($0).flatMap { $0 > 0 ? $0 : nil } }))
                        .keyboardType(.numbersAndPunctuation)
                        .modifier(FieldBox(width: 72))
                        .accessibilityLabel("Set \(number) time, minutes and seconds")
                }
                field("meters", spoken: String(localized: "Distance, meters"), value: Binding(
                    get: { set.targetDistanceMeters },
                    set: { set.targetDistanceMeters = PrescribedSetFields.positive($0) }),
                      decimal: true)
            }
        }
        .padding(.vertical, 2)
    }

    /// Nil for blank, zero, negative or not a number: blank stays blank.
    static func positive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    /// Kilograms read back in pounds to two decimals, so 100 lb is 100 and
    /// not 99.99999.
    static func shown(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    private func field(_ label: String, spoken: String, value: Binding<Double?>, decimal: Bool) -> some View {
        caption(label) {
            TextField(label, value: value, format: .number)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .modifier(FieldBox(width: decimal ? 72 : 56))
                .accessibilityLabel("Set \(number) \(spoken)")
        }
    }

    private func caption<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            content()
        }
    }
}

private struct FieldBox: ViewModifier {
    let width: CGFloat

    func body(content: Content) -> some View {
        content
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.textPrimary)
            .frame(width: width)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 7).stroke(Theme.textSecondary.opacity(0.75), lineWidth: 1)
            }
    }
}
