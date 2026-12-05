import Foundation
import LiftSync

// Formatting for the plan the phone pushes, kept in LiftKit rather than
// beside the wire types in LiftSync: it needs the watch's own `WeightUnit`,
// and the phone never renders a plan this way. It lives beside the rules it
// formats rather than in a view: "blank must never render as zero" is the
// whole point of these types, and a rule in a view's body cannot be tested.

extension WorkoutPlan.Source {
    public var displayName: String {
        switch self {
        case .routine:   return String(localized: "Routine")
        case .coachPlan: return String(localized: "From your coach")
        }
    }
}

extension PlanExercise {
    /// "Deadlift (Barbell)" — the same convention `DraftExercise` uses.
    public var displayName: String {
        guard let equipment, !equipment.isEmpty else { return name }
        return "\(name) (\(equipment.capitalized))"
    }
}

extension WorkoutPlan {

    /// Whether this is a plan for `date`'s local calendar day. A plan with no
    /// `scheduledFor` is not tied to a day and always is.
    ///
    /// The phone sends a plan when there is one and nothing when there is
    /// not, so without this a plan received on Monday was still offered as
    /// "Today" on Tuesday for as long as the app stayed alive, and a queued
    /// Monday push that arrived on Tuesday would put it back.
    public func isScheduled(for date: Date, calendar: Calendar = .current) -> Bool {
        guard let scheduledFor else { return true }
        return scheduledFor == WireDay.key(for: date, calendar: calendar)
    }
}

extension PrescribedSet {

    /// The weight alone — "185" — or `nil` when none is prescribed. Rounded
    /// the way a plate-loaded bar actually goes: whole numbers stay whole.
    public func weightText(unit: WeightUnit) -> String? {
        guard let weightKg else { return nil }
        return PlanFormat.weight(weightKg, unit: unit)
    }

    /// The big line on the Now screen: "185 x 5", "5 reps", "185 lb", or
    /// "—" when this set prescribes nothing at all. Never "0 x 5".
    ///
    /// `side` is the side the set is about to be done on, which the caller
    /// reads from the session rather than from the set: an each-side
    /// exercise's sets name no side of their own and are still done one limb
    /// at a time. It is appended as "30 x 8 · L", the separator the phone's
    /// own per-side counts use, and a set with no side reads exactly as it
    /// always has.
    public func headline(unit: WeightUnit, side: PlanSide? = nil) -> String {
        var text: String
        switch (weightText(unit: unit), reps) {
        case let (weight?, reps?): text = "\(weight) x \(reps)"
        case let (weight?, nil):   text = "\(weight) \(unit.abbreviation)"
        case let (nil, reps?):     text = "\(reps) reps"
        case (nil, nil):           text = "—"
        }
        if let side { text += " · \(side.shortLabel)" }
        return text
    }

    /// Everything the set prescribes, RPE included: "185 x 5 @8", and
    /// "30 x 8 @8 · L" with a side. The side goes last, as it does on the
    /// phone's own set rows, so the numbers stay together; a drop or
    /// rest-pause set's word follows the side, the order LIFT and Coach
    /// both read a set in: "30 x 12 · L drop", "65 x 4 · rest-pause".
    ///
    /// `kind` is passed in, like `side`, because whether a set is a drop set
    /// depends on where it stands in its exercise (`PlanExercise.kind(ofSet:)`).
    ///
    /// `rir` reads effort as reps in reserve: "185 x 5 RIR 2".
    public func summary(unit: WeightUnit, side: PlanSide? = nil,
                        kind: PlanSetKind? = nil, rir: Bool = false) -> String {
        var text = headline(unit: unit)
        if let rpe { text += " " + PlanFormat.effortInline(rpe, rir: rir) }
        let marks = [side?.shortLabel, kind?.label].compactMap { $0 }
        if !marks.isEmpty { text += " · " + marks.joined(separator: " ") }
        return text
    }
}

extension LastPerformed {
    /// "185x5 @8" — the reference line under the prescription. `nil` when the
    /// record holds no numbers worth showing, so the caller shows nothing at
    /// all rather than a dash pretending to be history.
    public func summary(unit: WeightUnit, rir: Bool = false) -> String? {
        var text = ""
        if let weightKg, let reps {
            text = "\(PlanFormat.weight(weightKg, unit: unit))x\(reps)"
        } else if let weightKg {
            text = "\(PlanFormat.weight(weightKg, unit: unit)) \(unit.abbreviation)"
        } else if let reps {
            text = "\(reps) reps"
        } else {
            return nil
        }
        if let rpe { text += " " + PlanFormat.effortInline(rpe, rir: rir) }
        return text
    }
}

public enum PlanFormat {
    /// Trailing ".0" is noise on a wrist; a real half-kilo is not.
    public static func weight(_ kilograms: Double, unit: WeightUnit) -> String {
        let value = unit.fromKilograms(kilograms)
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded()
            ? String(Int(rounded))
            : String(format: "%.1f", rounded)
    }

    public static func rpe(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    // MARK: - Effort as RIR (LIFT superproject spec
    // `2026-12-02-train-from-alpha-progression-design.md`, rule 4 and item 27)
    //
    // A port of LiftCore's `Effort`, which this package does not link: RIR is
    // 10 - RPE to two decimals, trailing zeros dropped, and an RPE outside
    // 0...10 keeps its RPE words. Only the words change; a set keeps RPE.

    /// "8" as RPE, "2" as RIR.
    public static func effortText(_ rpe: Double, rir: Bool) -> String {
        hundredths(asRIR(rpe, rir) ? 10 - rpe : rpe)
    }

    /// "@8", or "RIR 2" (an "@2" would read as RPE).
    public static func effortInline(_ rpe: Double, rir: Bool) -> String {
        asRIR(rpe, rir) ? String(localized: "RIR \(effortText(rpe, rir: rir))") : "@\(effortText(rpe, rir: rir))"
    }

    /// "RPE 8" or "RIR 2".
    public static func effortLabeled(_ rpe: Double, rir: Bool) -> String {
        "\(effortLabel(rpe, rir: rir)) \(effortText(rpe, rir: rir))"
    }

    /// The word for a stepper: "RPE" or "RIR".
    public static func effortLabel(_ rpe: Double? = nil, rir: Bool) -> String {
        rir && (rpe.map { (0...10).contains($0) } ?? true) ? "RIR" : "RPE"
    }

    private static func asRIR(_ rpe: Double, _ rir: Bool) -> Bool { rir && (0...10).contains(rpe) }

    /// Two decimals, half away from zero, trailing zeros dropped: 2.7, never
    /// 2.7000000000000002.
    static func hundredths(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }
}
