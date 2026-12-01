import Foundation
import LiftCore

/// The two lines under a planned day in Cook → Plan: the day's calories,
/// protein, carbs and fat, against the goal when one is saved (LIFT
/// superproject `docs/superpowers/specs/2026-11-30-plan-day-totals-design.md`).
///
/// The wording, the rounding and the "from N of M meals" rule are LiftKit's
/// `PlanDayTotals.lines`, shared by all six Cook builds and checked against
/// `Tests/Fixtures/plan-day-totals-cases.json`. What is LIFT iPhone's own is
/// which figures go in, and that lives here, with no view in it, for the
/// reason `ShoppingRows` has none: a rule in a view cannot be tested.
enum PlanDayLines {

    /// The meals planned for a day, in the order the day shows them: by meal
    /// type, then as the plan's query sorts them.
    static func meals(_ planned: [PlannedMeal], dayKey: String) -> [PlannedMeal] {
        let forDay = planned.filter { $0.dayKey == dayKey }
        return MealType.allCases.flatMap { type in forDay.filter { $0.mealType == type } }
    }

    /// One meal's figures: its own snapshot, scaled by its servings or per
    /// gram by its grams (`PlannedMeal.scaledNutrition`), which is exactly
    /// what logging it would write. Unrounded. Nil for a meal whose recipe
    /// had no macros; the kit never counts that as zero.
    static func figures(of meal: PlannedMeal) -> PlanDayTotals.Figures? {
        meal.scaledNutrition.map { PlanDayTotals.Figures($0) }
    }

    /// The goal to read the day against, or nil. LIFT keeps placeholder
    /// numbers in `goalCalories` and the rest until `goalIsSet`, and a
    /// placeholder is never shown as a goal.
    static func goal(isSet: Bool, calories: Double, protein: Double,
                     carbs: Double, fat: Double) -> PlanDayTotals.Figures? {
        guard isSet else { return nil }
        return PlanDayTotals.Figures(calories: calories, proteinG: protein, carbsG: carbs, fatG: fat)
    }

    /// Zero or two lines for a day.
    static func lines(_ planned: [PlannedMeal], dayKey: String, goal: PlanDayTotals.Figures?) -> [String] {
        PlanDayTotals.lines(meals: meals(planned, dayKey: dayKey).map(figures(of:)), goal: goal)
    }
}
