import Foundation

/// Every sentence the face reads, one key each. A sentence is one key with
/// placeholders, never parts joined in code. Numbers are formatted first, then
/// interpolated as text, so the catalog never decides how a number reads.
///
/// The words live in the app's and the extension's own String Catalogs, not in
/// this package, which has no resources: `String(localized:)` reads the main
/// bundle. `FaceWordsCatalogTests` fails on a key with no Spanish.
public enum FaceWords {
    public static func kcalOfGoal(_ eaten: String, _ goal: String) -> String {
        String(localized: "\(eaten) / \(goal) kcal")
    }
    public static func kcalNothingYet(_ eaten: String, _ goal: String) -> String {
        String(localized: "\(eaten) of \(goal) kcal")
    }
    public static func kcalOnly(_ eaten: String) -> String {
        String(localized: "\(eaten) kcal")
    }

    public static func protein(_ eaten: String, _ goal: String) -> String { String(localized: "P \(eaten)/\(goal)") }
    public static func carbs(_ eaten: String, _ goal: String) -> String { String(localized: "C \(eaten)/\(goal)") }
    public static func fat(_ eaten: String, _ goal: String) -> String { String(localized: "F \(eaten)/\(goal)") }
    public static func proteinOnly(_ eaten: String) -> String { String(localized: "P \(eaten)") }
    public static func carbsOnly(_ eaten: String) -> String { String(localized: "C \(eaten)") }
    public static func fatOnly(_ eaten: String) -> String { String(localized: "F \(eaten)") }

    public static func asOf(_ time: String) -> String { String(localized: "as of \(time)") }
    public static func steps(_ count: String) -> String { String(localized: "\(count) steps") }
    public static var stepsAllow: String { String(localized: "Steps: allow in LIFT") }
    /// The one word under the walking figure on a circular complication.
    public static var allow: String { String(localized: "allow") }

    // Workout mode.
    public static func plannedTitle(_ exercise: String, _ number: Int, _ count: Int) -> String {
        String(localized: "\(exercise) · set \(number) of \(count)")
    }
    public static func freestyleTitle(_ number: Int) -> String { String(localized: "Freestyle · set \(number)") }
    /// The label beside a rest countdown. The digits are the platform's own.
    public static var rest: String { String(localized: "rest") }

    // Spoken forms, for VoiceOver and the complication's accessibility label.
    public static func spokenCalories(_ eaten: String, _ goal: String) -> String {
        String(localized: "\(eaten) calories of \(goal)")
    }
    public static func spokenCaloriesOnly(_ eaten: String) -> String { String(localized: "\(eaten) calories") }
    public static func spokenProtein(_ eaten: String, _ goal: String) -> String {
        String(localized: "Protein \(eaten) of \(goal) grams")
    }
    public static func spokenCarbs(_ eaten: String, _ goal: String) -> String {
        String(localized: "Carbs \(eaten) of \(goal) grams")
    }
    public static func spokenFat(_ eaten: String, _ goal: String) -> String {
        String(localized: "Fat \(eaten) of \(goal) grams")
    }
    public static func spokenProteinOnly(_ eaten: String) -> String { String(localized: "Protein \(eaten) grams") }
    public static func spokenCarbsOnly(_ eaten: String) -> String { String(localized: "Carbs \(eaten) grams") }
    public static func spokenFatOnly(_ eaten: String) -> String { String(localized: "Fat \(eaten) grams") }

    /// Every key above, as the String Catalog spells it. Keep in step with the
    /// functions: `FaceWordsCatalogTests` reads it.
    public static let all: [String] = [
        "%@ / %@ kcal", "%@ of %@ kcal", "%@ kcal",
        "P %@/%@", "C %@/%@", "F %@/%@", "P %@", "C %@", "F %@",
        "as of %@", "%@ steps", "Steps: allow in LIFT", "allow",
        "%@ calories of %@", "%@ calories",
        "Protein %@ of %@ grams", "Carbs %@ of %@ grams", "Fat %@ of %@ grams",
        "Protein %@ grams", "Carbs %@ grams", "Fat %@ grams",
        "%@ · set %lld of %lld", "Freestyle · set %lld", "rest",
    ]
}
