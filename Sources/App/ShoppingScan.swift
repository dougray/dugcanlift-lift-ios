import Foundation

/// What Scan beside "Add an item" does with a code: the same lookup food
/// search uses (`BarcodeLookup`: remembered foods, then the bundled USDA
/// database, everything on the phone), so the two cannot disagree about what a
/// code is.
///
/// A found product is one line, "{name}, {brand}", or the name alone with no
/// brand. A miss adds nothing and says so in the words every build uses. A
/// value type with no view in it, so `scanMissAddsNothing` can read it.
enum ShoppingScan {
    enum Result: Equatable {
        /// The line to add.
        case add(String)
        /// A code that read cleanly and that nothing on the phone knows.
        case miss
        /// A code that did not read cleanly.
        case didNotScanCleanly
    }

    static func result(for outcome: BarcodeLookup.Outcome) -> Result {
        switch outcome {
        case .remembered(let food), .branded(let food):
            return .add(itemText(name: food.name, brand: food.brand))
        case .unknown: return .miss
        case .didNotScanCleanly: return .didNotScanCleanly
        }
    }

    static func itemText(name: String, brand: String?) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let brand = brand?.trimmingCharacters(in: .whitespacesAndNewlines), !brand.isEmpty else {
            return name
        }
        return "\(name), \(brand)"
    }
}
