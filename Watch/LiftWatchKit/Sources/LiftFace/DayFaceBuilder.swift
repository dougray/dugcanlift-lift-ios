import Foundation
import LiftSync

/// The day, ready to draw: the same words on every surface and on both watches.
public struct DayFace: Equatable, Sendable {
    public struct Figure: Equatable, Sendable {
        public var text: String
        /// Strictly above a set goal. Drawn red, and the text reads the same without it.
        public var isOver: Bool
    }
    public var kcal: Figure
    public var macros: [Figure]
    public var staleLabel: String?
    public var steps: String?

    /// kcal, the macros joined by two spaces, the stale label, the steps.
    public var lines: [String] {
        var out = [kcal.text, macros.map(\.text).joined(separator: "  ")]
        if let staleLabel { out.append(staleLabel) }
        if let steps { out.append(steps) }
        return out
    }

    public var accessibilityText: String
}

/// The phone's total, plus the watch's own entries the phone has not counted.
public enum DayTotalsReconciler {
    public struct Macros: Equatable, Sendable {
        public var kcal: Double, protein: Double, carbs: Double, fat: Double
    }

    /// - Phone totals count only for today.
    /// - A ledger entry counts when it is today's and either it has no phone
    ///   id (a bundled-library food the phone never gets), or the phone has not
    ///   acknowledged it, or it was acknowledged but the phone's total was made
    ///   before that, so the food is not in it yet. At or after the
    ///   acknowledgement the phone's total includes it and it is not counted.
    /// - Totals that name the entry (`watchFoodIDs`) already include it, so it is
    ///   not counted, whether or not the acknowledgement has arrived. That is what
    ///   keeps a food from counting twice when the totals get here first.
    public static func total(todayKey: String, ledger: [DayLedger.Entry], phone: DayTotals?)
        -> (macros: Macros, phoneUsed: DayTotals?) {
        let used = phone.flatMap { $0.dayKey == todayKey ? $0 : nil }
        var sum = Macros(kcal: used?.calories ?? 0, protein: used?.protein ?? 0,
                         carbs: used?.carbs ?? 0, fat: used?.fat ?? 0)
        for entry in ledger where entry.dayKey == todayKey {
            let counted: Bool
            if let id = entry.syncID, used?.watchFoodIDs?.contains(id) == true {
                counted = false
            } else if entry.syncID == nil || entry.acknowledgedAt == nil {
                counted = true
            } else if let used, let acked = entry.acknowledgedAt {
                counted = used.generatedAt < acked
            } else {
                counted = true
            }
            guard counted else { continue }
            sum.kcal += entry.kcal
            sum.protein += entry.protein
            sum.carbs += entry.carbs
            sum.fat += entry.fat
        }
        return (sum, used)
    }
}

public enum DayFaceBuilder {
    static let staleAfter: TimeInterval = 7_200

    public static func build(now: Date, calendar: Calendar = .current, locale: Locale = .current,
                             ledger: [DayLedger.Entry], phone: DayTotals?, goals: DayGoals?,
                             steps: StepsState) -> DayFace {
        let todayKey = WireDay.key(for: now, calendar: calendar)
        let (sum, phoneUsed) = DayTotalsReconciler.total(todayKey: todayKey, ledger: ledger, phone: phone)

        // Truncated toward zero, as the phone's Home does, so the face never
        // reads a calorie above it. A figure that is not a number reads zero.
        func whole(_ value: Double) -> Int {
            guard value.isFinite else { return 0 }
            return Int(max(-1e15, min(1e15, value)).rounded(.towardZero))
        }
        let kcal = whole(sum.kcal), protein = whole(sum.protein), carbs = whole(sum.carbs), fat = whole(sum.fat)
        let logged = [sum.kcal, sum.protein, sum.carbs, sum.fat].contains { $0.isFinite && $0 != 0 }

        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.maximumFractionDigits = 0
        func text(_ value: Int) -> String { formatter.string(from: NSNumber(value: value)) ?? String(value) }

        // No goal is not a zero goal: nil, or no calorie goal, reads totals only.
        let goalSet = (goals?.calories ?? 0) > 0
        func goalValue(_ value: Double?) -> Int? {
            guard goalSet, let value, value > 0 else { return nil }
            return whole(value)
        }
        let kcalGoal = goalValue(goals?.calories)

        let kcalFigure: DayFace.Figure
        if let kcalGoal {
            let body = logged ? FaceWords.kcalOfGoal(text(kcal), text(kcalGoal))
                              : FaceWords.kcalNothingYet(text(kcal), text(kcalGoal))
            kcalFigure = .init(text: body, isOver: kcal > kcalGoal)
        } else {
            kcalFigure = .init(text: FaceWords.kcalOnly(text(kcal)), isOver: false)
        }

        func figure(_ eaten: Int, _ goal: Int?, of: (String, String) -> String,
                    only: (String) -> String) -> DayFace.Figure {
            guard let goal else { return .init(text: only(text(eaten)), isOver: false) }
            return .init(text: of(text(eaten), text(goal)), isOver: eaten > goal)
        }
        let p = figure(protein, goalValue(goals?.protein), of: FaceWords.protein, only: FaceWords.proteinOnly)
        let c = figure(carbs, goalValue(goals?.carbs), of: FaceWords.carbs, only: FaceWords.carbsOnly)
        let f = figure(fat, goalValue(goals?.fat), of: FaceWords.fat, only: FaceWords.fatOnly)

        var stale: String?
        if let used = phoneUsed, now.timeIntervalSince(used.generatedAt) > staleAfter {
            let time = DateFormatter()
            time.locale = locale
            time.calendar = calendar
            time.timeZone = calendar.timeZone
            time.dateStyle = .none
            time.timeStyle = .short
            stale = FaceWords.asOf(time.string(from: used.generatedAt).lowercased())
        }

        let stepsLine: String?
        switch steps {
        case .count(let n): stepsLine = FaceWords.steps(text(n))
        case .needsPermission: stepsLine = FaceWords.stepsAllow
        case .unknown: stepsLine = nil
        }

        var spoken = [kcalGoal.map { FaceWords.spokenCalories(text(kcal), text($0)) }
                      ?? FaceWords.spokenCaloriesOnly(text(kcal))]
        spoken.append(goalValue(goals?.protein).map { FaceWords.spokenProtein(text(protein), text($0)) }
                      ?? FaceWords.spokenProteinOnly(text(protein)))
        spoken.append(goalValue(goals?.carbs).map { FaceWords.spokenCarbs(text(carbs), text($0)) }
                      ?? FaceWords.spokenCarbsOnly(text(carbs)))
        spoken.append(goalValue(goals?.fat).map { FaceWords.spokenFat(text(fat), text($0)) }
                      ?? FaceWords.spokenFatOnly(text(fat)))
        if let stale { spoken.append(stale) }
        if let stepsLine { spoken.append(stepsLine) }

        return DayFace(kcal: kcalFigure, macros: [p, c, f], staleLabel: stale, steps: stepsLine,
                       accessibilityText: spoken.joined(separator: ". "))
    }
}
