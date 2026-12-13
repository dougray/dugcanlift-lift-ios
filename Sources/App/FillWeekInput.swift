import Foundation
import SwiftData
import LiftCore

/// Fill my week, as LIFT iPhone feeds it (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 19).
///
/// The search and its summary are LiftKit's `FillWeek`, shared by all six Cook
/// builds and checked against `Tests/Fixtures/fill-week-cases.json`. What is
/// LIFT iPhone's own is what goes in, and that lives here with no view in it:
///
/// - a planned meal's figures are its own scaled snapshot
///   (`PlanDayLines.figures(of:)`), the figures day totals already read;
/// - the goal is `PlanDayLines.goal`, so a placeholder is never aimed at;
/// - a recipe's tags come from the `RecipeTagStore` side-car;
/// - the slots asked for are remembered on the device under `fillWeekSlots`,
///   never in a backup.
///
/// Fill pretends to no more than it does: it ranks recipes, says counts, and
/// books nothing the person has not seen (`FillWeekReview.book`).
enum FillWeekInput {

    /// Where the four meal toggles are remembered: a list of meal words.
    static let slotsKey = "fillWeekSlots"
    /// Breakfast, lunch and dinner on, snack off, until the person chooses.
    static let defaultSlots = ["breakfast", "lunch", "dinner"]

    /// The remembered slots, in meal order. Junk is dropped; nothing stored
    /// reads as the default.
    static func slots(in defaults: UserDefaults) -> [String] {
        guard let stored = defaults.stringArray(forKey: slotsKey) else { return defaultSlots }
        return FillWeek.mealWords.filter(stored.contains)
    }

    static func setSlots(_ slots: [String], in defaults: UserDefaults) {
        defaults.set(FillWeek.mealWords.filter(slots.contains), forKey: slotsKey)
    }

    /// Why the button is off, with the one line said under it.
    enum Unavailable: Equatable {
        case noGoal
        case noMacros

        var line: String {
            switch self {
            case .noGoal: return FillWeekWords.needsGoal
            case .noMacros: return FillWeekWords.noMacros
            }
        }
    }

    /// Nil when Fill can run: a goal with calories above 0, and at least one
    /// recipe with macros (the all-zero "macros not set" shape is none).
    static func unavailable(goal: PlanDayTotals.Figures?, recipes: [Recipe]) -> Unavailable? {
        guard let goal, goal.calories.isFinite, goal.calories > 0 else { return .noGoal }
        guard recipes.contains(where: { PlanDayTotals.hasNutrition(perServing($0)) }) else { return .noMacros }
        return nil
    }

    static func perServing(_ recipe: Recipe) -> PlanDayTotals.Figures? {
        recipe.nutritionPerServing.map { PlanDayTotals.Figures($0) }
    }

    /// The id the search sees: the UUID lowercased, as every other build
    /// writes one, so a tie broken by id breaks the same way.
    static func searchID(_ id: UUID) -> String { id.uuidString.lowercased() }

    static func request(today: String, days: [String], slots: [String], goal: PlanDayTotals.Figures?,
                        chip: String?, recipes: [Recipe], tags: [UUID: [String]],
                        planned: [PlannedMeal]) -> FillWeek.Request {
        FillWeek.Request(
            today: today,
            days: days,
            slots: slots,
            goal: goal,
            chip: chip,
            recipes: recipes.map {
                FillWeek.Recipe(id: searchID($0.id), name: $0.name, perServing: perServing($0),
                                tags: tags[$0.id] ?? [])
            },
            planned: planned.filter { days.contains($0.dayKey) }.map {
                FillWeek.Planned(day: $0.dayKey, slot: $0.mealType.rawValue, recipeID: searchID($0.recipeID),
                                 figures: PlanDayLines.figures(of: $0))
            })
    }
}

/// Every word Fill my week says on LIFT. Spec section 19, verbatim; the
/// summary lines are the kit's (`FillWeek.summary`).
enum FillWeekWords {
    static let fillMyWeek = String(localized: "Fill my week")
    static let intro = String(localized: "Picks from your recipes to come close to your goal each day.")
    static let nothingUntilAdded = String(localized: "Nothing is planned until you add it.")
    static let mealsToFill = String(localized: "Meals to fill")
    static let recipes = String(localized: "Recipes")
    static let rules = String(localized: "Only empty meals are filled. A recipe is used at most once a day and twice a week.")
    static let mealTagRule = String(localized: "A recipe tagged breakfast, lunch, dinner or snack is used only for that meal.")
    static let suggest = String(localized: "Suggest")
    static let needsGoal = String(localized: "Fill my week needs your goal. Set one first.")
    static let noMacros = String(localized: "None of your recipes has macros yet.")
    static let alreadyPlanned = String(localized: "Already planned:")
    static let change = String(localized: "Change")
    static let remove = String(localized: "Remove")
    static let back = String(localized: "Back")
    static let cancel = String(localized: "Cancel")

    /// The review's servings menu: Coach iPhone's `servingOptions`. The search
    /// itself only picks 0.5 to 2.
    static let servingOptions: [Double] = [0.5, 1, 1.5, 2, 3, 4]

    /// "Add 18 meals to the plan" / "Add 1 meal to the plan".
    static func add(_ count: Int) -> String {
        String(localized: "Add \(count) meals to the plan")

    }

    static func servingsOf(_ recipeName: String) -> String { String(localized: "Servings of \(recipeName)") }
    static func changeLabel(day: String, mealType: MealType) -> String { String(localized: "Change \(day) \(mealType.displayName.lowercased())") }
    static func removeLabel(_ recipeName: String) -> String { String(localized: "Remove \(recipeName) from the suggestions") }
    static func alreadyPlanned(_ recipeName: String) -> String { "\(alreadyPlanned) \(recipeName)" }

    /// Every fixed sentence Fill shows, for the test that no Fill string grades.
    static let fixed = [fillMyWeek, intro, nothingUntilAdded, mealsToFill, recipes, rules, mealTagRule,
                        suggest, needsGoal, noMacros, alreadyPlanned, change, remove, back, cancel]
}

/// The review: what the search picked, which the person changes, re-serves or
/// removes before anything is booked. A value with no view in it, so the rule
/// that the day lines are day totals over planned plus suggested meals can be
/// tested, and so can the rule that nothing is booked until Add.
struct FillWeekReview: Equatable {

    struct Suggestion: Identifiable, Equatable {
        let id: UUID
        let dayKey: String
        let mealType: MealType
        var recipeID: UUID
        var recipeName: String
        var servings: Double
        /// Set when Change returned grams; the row then has no servings menu.
        var amountGrams: Double?
    }

    /// The kit's summary of the search, fixed when it ran.
    let summary: [String]
    /// The days that had a pick, in plan order. A day stays when its last
    /// suggestion is removed, so its lines still say where it stands.
    let dayKeys: [String]
    private(set) var suggestions: [Suggestion]

    init(result: FillWeek.Result, recipes: [Recipe]) {
        let byID = Dictionary(recipes.map { (FillWeekInput.searchID($0.id), $0) },
                              uniquingKeysWith: { first, _ in first })
        summary = FillWeek.summary(result)
        var days: [String] = []
        var suggestions: [Suggestion] = []
        for pick in result.picks {
            guard let recipe = byID[pick.recipeID], let type = MealType(rawValue: pick.slot) else { continue }
            if !days.contains(pick.day) { days.append(pick.day) }
            suggestions.append(Suggestion(id: UUID(), dayKey: pick.day, mealType: type, recipeID: recipe.id,
                                          recipeName: recipe.name, servings: pick.servings, amountGrams: nil))
        }
        dayKeys = days
        self.suggestions = suggestions
    }

    func suggestions(on dayKey: String) -> [Suggestion] {
        suggestions.filter { $0.dayKey == dayKey }
    }

    /// The add button's words, or nil when nothing is left (it is hidden).
    var addTitle: String? { suggestions.isEmpty ? nil : FillWeekWords.add(suggestions.count) }

    mutating func remove(_ id: UUID) {
        suggestions.removeAll { $0.id == id }
    }

    mutating func setServings(_ servings: Double, for id: UUID) {
        guard let index = suggestions.firstIndex(where: { $0.id == id }) else { return }
        suggestions[index].servings = servings
        suggestions[index].amountGrams = nil
    }

    /// What the plan's own recipe picker returned for that day and meal.
    mutating func replace(_ id: UUID, with recipe: Recipe, servings: Double, amountGrams: Double?) {
        guard let index = suggestions.firstIndex(where: { $0.id == id }) else { return }
        suggestions[index].recipeID = recipe.id
        suggestions[index].recipeName = recipe.name
        suggestions[index].servings = servings
        suggestions[index].amountGrams = amountGrams
    }

    /// One suggestion's figures, exactly as the meal it would book scales its
    /// snapshot (`PlannedMeal.scaledNutrition`): per gram by its grams when the
    /// picker gave grams and the recipe is weighed, otherwise per serving by
    /// its servings. Nil for a recipe without macros, never zero.
    static func figures(of suggestion: Suggestion, recipe: Recipe?) -> PlanDayTotals.Figures? {
        guard let recipe else { return nil }
        if let grams = suggestion.amountGrams, let perGram = recipe.nutritionPerGram {
            return PlanDayTotals.Figures(perGram.scaled(by: grams))
        }
        return recipe.nutritionPerServing.map { PlanDayTotals.Figures($0.scaled(by: suggestion.servings)) }
    }

    /// The day's lines as they would read: the kit's day lines over the day's
    /// planned meals and the suggestions as they stand, in meal order.
    func lines(dayKey: String, planned: [PlannedMeal], recipes: [UUID: Recipe],
               goal: PlanDayTotals.Figures?) -> [String] {
        let existing = PlanDayLines.meals(planned, dayKey: dayKey)
        let suggested = suggestions(on: dayKey)
        let figures = MealType.allCases.flatMap { type in
            existing.filter { $0.mealType == type }.map(PlanDayLines.figures(of:))
                + suggested.filter { $0.mealType == type }.map { Self.figures(of: $0, recipe: recipes[$0.recipeID]) }
        }
        return PlanDayTotals.lines(meals: figures, goal: goal)
    }

    /// Books every suggestion left, in one save, as ordinary planned meals at
    /// noon of their day. The only place Fill writes anything.
    @discardableResult
    func book(recipes: [UUID: Recipe], in context: ModelContext,
              calendar: Calendar = .current) -> [PlannedMeal] {
        var booked: [PlannedMeal] = []
        for suggestion in suggestions {
            guard let recipe = recipes[suggestion.recipeID], let day = DayKey.date(from: suggestion.dayKey) else {
                continue
            }
            let at = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
            let meal = PlannedMeal(recipe: recipe, mealType: suggestion.mealType, plannedFor: at,
                                   servings: suggestion.servings, amountGrams: suggestion.amountGrams)
            context.insert(meal)
            booked.append(meal)
        }
        try? context.save()
        return booked
    }
}
