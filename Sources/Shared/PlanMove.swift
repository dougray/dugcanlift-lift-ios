import Foundation
import LiftCore

/// Moving a planned meal to another day or meal: Cook → Plan's Move glyph and
/// sheet, and a drag onto a slot (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 20). Both end here, so the two cannot move a meal differently.
///
/// A value rule with no view in it, for the reason `PlanDayLines` has none: a
/// rule in a view cannot be tested.
///
/// - The meal keeps its id, recipe, servings or grams, and snapshot. Only its
///   day and meal change, and `dayKey` and `plannedFor` are set together
///   (noon of the new day, as adding a meal does), as `PlannedMeal` requires.
/// - A slot already holding a meal takes this one beside it. Nothing is
///   swapped or replaced.
/// - A move to its own slot does nothing.
/// - **A logged meal does not move**: it is in the food log on its day, so it
///   has no Move and does not drag.
enum PlanMove {

    /// Whether a meal can be moved at all.
    static func canMove(_ meal: PlannedMeal) -> Bool { !meal.isLogged }

    /// Whether a move to this day and meal would change nothing.
    static func isOwnSlot(_ meal: PlannedMeal, day: Date, mealType: MealType) -> Bool {
        meal.dayKey == DayKey.make(from: day) && meal.mealType == mealType
    }

    /// Moves the meal. Returns whether anything changed; the caller saves.
    @discardableResult
    static func move(_ meal: PlannedMeal, to day: Date, mealType: MealType,
                     calendar: Calendar = .current) -> Bool {
        guard canMove(meal), !isOwnSlot(meal, day: day, mealType: mealType) else { return false }
        // Midday, not midnight, as `MealPlanView.add` plans one.
        let at = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        meal.plannedFor = at
        meal.dayKey = DayKey.make(from: at)
        meal.mealType = mealType
        return true
    }

    /// What a screen reader hears after a move: "Moved Turkey chili to
    /// Tuesday, dinner." The day as the plan labels it, the meal lowercased.
    static func announcement(_ recipeName: String, dayLabel: String, mealType: MealType) -> String {
        String(localized: "Moved \(recipeName) to \(dayLabel), \(mealType.displayName.lowercased()).")
    }
}

/// The Move sheet's choice, as a value: it starts on the meal's own day and
/// meal, and Move is offered only once one of them changes.
struct PlanMoveChoice: Equatable {
    var dayKey: String
    var mealType: MealType
    let originalDayKey: String
    let originalMealType: MealType

    init(dayKey: String, mealType: MealType) {
        self.dayKey = dayKey
        self.mealType = mealType
        originalDayKey = dayKey
        originalMealType = mealType
    }

    var canMove: Bool { dayKey != originalDayKey || mealType != originalMealType }

    static func title(_ recipeName: String) -> String { String(localized: "Move \(recipeName)") }
}
