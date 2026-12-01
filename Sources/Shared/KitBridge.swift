import Foundation
import LiftCore

// TEMPORARY. Delete this file when LiftKit's `shopping-aisles` branch lands
// (1.21.0): every type here is the documented interface of a LiftKit type
// that is being written in parallel (LIFT superproject,
// `docs/superpowers/plans/2026-11-30-recime-features.md`, Task K2 and plans
// 1-3), so the screens could be built before the kit was pushed. The kit's
// versions are the rules every Cook build is tested against; nothing here is.

/// The ten aisles, in display order. The kit's `ShoppingAisle`.
enum ShoppingAisle: String, CaseIterable, Codable, Sendable {
    case produce, meat, dairy, bakery, frozen, canned, pantry, spices, drinks, other

    var title: String {
        switch self {
        case .produce: return "Produce"
        case .meat: return "Meat & seafood"
        case .dairy: return "Dairy & eggs"
        case .bakery: return "Bakery"
        case .frozen: return "Frozen"
        case .canned: return "Canned & jarred"
        case .pantry: return "Pantry"
        case .spices: return "Spices"
        case .drinks: return "Drinks"
        case .other: return "Other"
        }
    }

    static let cannedUnits: Set<String> = ["can", "cans", "jar", "jars", "tin", "tins"]

    static func aisle(for name: String, unit: String? = nil) -> ShoppingAisle {
        if let unit, cannedUnits.contains(unit.lowercased()) { return .canned }
        let words = name.precomposedStringWithCanonicalMapping.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        guard !words.isEmpty else { return .other }
        var best: (length: Int, start: Int, aisle: ShoppingAisle)?
        for (phrase, aisle) in table {
            let target = phrase.split(separator: " ").map(String.init)
            guard target.count <= words.count else { continue }
            for start in 0...(words.count - target.count) {
                let fits = target.indices.allSatisfy { matches(words[start + $0], target[$0]) }
                guard fits else { continue }
                if best == nil || target.count > best!.length
                    || (target.count == best!.length && start > best!.start) {
                    best = (target.count, start, aisle)
                }
            }
        }
        return best?.aisle ?? .other
    }

    /// The added-line rule: the text as `IngredientParser` reads it when it
    /// finds a quantity; otherwise "Name, amounts", the shape Add ingredients
    /// writes. Text that reads nothing is Other.
    static func aisle(forAddedText text: String) -> ShoppingAisle {
        guard let read = reads(text) else { return .other }
        return aisle(for: read.item, unit: read.unit)
    }

    static func reads(_ text: String) -> (item: String, unit: String?)? {
        let whole = IngredientParser.parse(text, sortOrder: 0)
        if whole.qty != nil, let item = whole.item, !item.isEmpty { return (item, whole.unit) }
        guard let comma = text.lastIndex(of: ",") else { return nil }
        let name = text[..<comma].trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = text[text.index(after: comma)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !tail.isEmpty else { return nil }
        let amounts = IngredientParser.parse(tail + " item", sortOrder: 0)
        guard amounts.qty != nil else { return nil }
        return (name, amounts.unit)
    }

    static func grouped(_ lines: [ShoppingListLine]) -> [(aisle: ShoppingAisle, lines: [ShoppingListLine])] {
        allCases.compactMap { aisle in
            let inAisle = lines.filter { $0.aisle == aisle }
            return inAisle.isEmpty ? nil : (aisle, inAisle)
        }
    }

    private static func matches(_ word: String, _ target: String) -> Bool {
        if word == target { return true }
        if word.hasSuffix("es"), String(word.dropLast(2)) == target { return true }
        if word.hasSuffix("s"), String(word.dropLast()) == target { return true }
        return false
    }

    private static let table: [String: ShoppingAisle] = {
        var t: [String: ShoppingAisle] = [:]
        func add(_ aisle: ShoppingAisle, _ words: [String]) { words.forEach { t[$0] = aisle } }
        add(.produce, ["apple", "banana", "lemon", "lime", "orange", "tomato", "tomato", "potato",
                       "onion", "garlic", "carrot", "celery", "spinach", "lettuce", "kale", "cucumber",
                       "pepper", "bell pepper", "jalapeño", "avocado", "broccoli", "cauliflower",
                       "zucchini", "mushroom", "ginger", "cilantro", "parsley", "basil", "berry",
                       "blueberry", "strawberry", "squash", "butternut squash", "sweet potato",
                       "cabbage", "scallion", "green onion", "shallot", "herb", "mint", "grape"])
        add(.meat, ["chicken", "chicken breast", "chicken thigh", "beef", "ground beef", "steak",
                    "pork", "bacon", "sausage", "turkey", "ground turkey", "lamb", "salmon", "tuna",
                    "shrimp", "fish", "cod", "ham"])
        add(.dairy, ["milk", "butter", "cheese", "cream cheese", "yogurt", "greek yogurt", "egg",
                     "cream", "sour cream", "heavy cream", "parmesan", "mozzarella", "feta",
                     "cottage cheese", "crème fraîche"])
        add(.bakery, ["bread", "bun", "tortilla", "bagel", "pita", "roll", "baguette"])
        add(.frozen, ["frozen peas", "ice cream", "frozen berry", "ice"])
        add(.canned, ["coconut milk", "tomato paste", "canned tomato", "chickpea", "black bean",
                      "kidney bean", "tomato sauce", "diced tomato", "salsa"])
        add(.pantry, ["rice", "pasta", "flour", "sugar", "oil", "olive oil", "vinegar", "oat",
                      "honey", "peanut butter", "soy sauce", "stock", "chicken stock", "broth",
                      "beef broth", "baking powder", "baking soda", "yeast", "almond", "almond milk",
                      "lentil", "quinoa", "maple syrup", "noodle", "cornstarch"])
        add(.spices, ["salt", "black pepper", "cumin", "paprika", "cinnamon", "oregano", "chili powder",
                      "garlic powder", "onion powder", "thyme", "nutmeg", "turmeric",
                      "lemon pepper seasoning", "seasoning", "bay leaf", "red pepper flake"])
        add(.drinks, ["water", "coffee", "tea", "juice", "wine", "beer", "soda"])
        // "Other is fine, a wrong aisle is not": water and ice are left out on
        // purpose by the kit's table; the bridge keeps that.
        t["water"] = nil
        return t
    }()
}

extension ShoppingListLine {
    /// The kit stamps this in `ShoppingList.build`. Until then: a can or jar
    /// unit is canned, otherwise the line's key.
    var aisle: ShoppingAisle {
        if amounts.keys.contains(where: { ShoppingAisle.cannedUnits.contains($0.lowercased()) }) {
            return .canned
        }
        return ShoppingAisle.aisle(for: key)
    }
}

/// Cook mode's rules. The kit's `CookMode`.
struct CookMode: Equatable {
    static let noSteps = "This recipe has no steps yet."

    let steps: [String]
    let recipeServings: Double
    private(set) var index = 0
    var servings: Double

    init(steps: [String], recipeServings: Double) {
        self.steps = steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.recipeServings = recipeServings
        self.servings = recipeServings > 0 ? recipeServings : 1
    }

    var hasSteps: Bool { !steps.isEmpty }
    var canGoBack: Bool { index > 0 }
    var canGoNext: Bool { index < steps.count - 1 }
    mutating func next() { if canGoNext { index += 1 } }
    mutating func back() { if canGoBack { index -= 1 } }
    mutating func go(to step: Int) { index = min(max(step, 0), max(steps.count - 1, 0)) }
    mutating func stepServings(by delta: Double) { servings = max(1, servings + delta) }
    var stepLabel: String { "Step \(index + 1) of \(steps.count)" }
    var factor: Double { servings / (recipeServings > 0 ? recipeServings : 1) }

    func ingredientLines(_ ingredients: [RecipeIngredient]) -> [String] {
        ingredients.sorted { $0.sortOrder < $1.sortOrder }.map { ingredient in
            guard let qty = ingredient.qty, let item = ingredient.item else { return ingredient.rawText }
            let unit = IngredientParser.isCount(ingredient.unit) ? nil : ingredient.unit
            return [CookFormat.trimmed(qty * factor), unit, item].compactMap { $0 }.joined(separator: " ")
        }
    }
}

/// The tag rules. The kit's `RecipeTags`.
enum RecipeTags {
    static func normalize(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in tags {
            let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, seen.insert(tag.lowercased()).inserted else { continue }
            out.append(tag)
        }
        return out
    }

    static func lenient(_ json: Any?) -> [String] {
        guard let array = json as? [Any] else { return [] }
        return normalize(array.compactMap { $0 as? String })
    }

    static func union(local: [String], incoming: [String]) -> [String] {
        normalize(local + incoming)
    }

    static func chips(_ tagsByRecipe: [[String]]) -> [String] {
        var count: [String: Int] = [:]
        var spellings: [String: [String: Int]] = [:]
        for tags in tagsByRecipe {
            for tag in normalize(tags) {
                count[tag.lowercased(), default: 0] += 1
                spellings[tag.lowercased(), default: [:]][tag, default: 0] += 1
            }
        }
        let shown: [String: String] = spellings.mapValues { forms in
            forms.sorted { $0.value != $1.value ? $0.value > $1.value : codePoints($0.key, $1.key) }.first!.key
        }
        return count.keys.sorted { a, b in
            count[a]! != count[b]! ? count[a]! > count[b]! : codePoints(shown[a]!, shown[b]!)
        }.map { shown[$0]! }
    }

    static func matches(_ tags: [String], chip: String?) -> Bool {
        guard let chip else { return true }
        return tags.contains { $0.lowercased() == chip.lowercased() }
    }

    static func selection(after chip: String?, chips: [String]) -> String? {
        guard let chip else { return nil }
        return chips.first { $0.lowercased() == chip.lowercased() }
    }

    static func suggestions(typed: String, existing: [String], chips: [String]) -> [String] {
        let needle = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let have = Set(existing.map { $0.lowercased() })
        return chips.filter { !have.contains($0.lowercased()) && (needle.isEmpty || $0.lowercased().contains(needle)) }
    }

    private static func codePoints(_ a: String, _ b: String) -> Bool {
        Array(a.unicodeScalars.map(\.value)).lexicographicallyPrecedes(b.unicodeScalars.map(\.value))
    }
}

/// The photo text join. The kit's `PhotoRecipeText`.
enum PhotoRecipeText {
    static let maxPictures = 4

    static func join(_ pictures: [[[String]]]) -> String {
        pictures.compactMap { blocks -> String? in
            let text = blocks.compactMap { lines -> String? in
                let kept = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                return kept.isEmpty ? nil : kept.joined(separator: "\n")
            }
            return text.isEmpty ? nil : text.joined(separator: "\n\n")
        }.joined(separator: "\n\n")
    }
}
