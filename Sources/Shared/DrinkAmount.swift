import Foundation
import LiftCore

/// A drink's amount: what a bundled product listed per 100 ml is logged in, and
/// how a backup says it (`food[].amountMl`, BACKUP-FORMAT.md).
///
/// A drink has no weight to record, so an entry for one carries `quantity` and
/// a `servingUnit` of "ml" or "fl oz" and **no `amountGrams`**. Nothing else
/// logs in either unit (a weighed food is "g" or "oz", a recipe or a legacy
/// entry a serving), so that pair *is* the mark of a drink -- there is no flag
/// on the model, and none is needed. Milliliters are the one amount a backup
/// carries, whatever the person sees: fl oz is display.
///
/// Values with no view and no store in them, for the reason `MacroFields` is
/// one. `FoodEntryEdit` reads them to edit a drink by volume, `BackupStore` to
/// write and read `amountMl`.
enum DrinkAmount {
    static let millilitersPerFluidOunce = 29.5735295625

    /// Milliliters in one of `servingUnit`, or nil when it is not a volume
    /// unit this app logs a drink in.
    static func milliliters(perUnit servingUnit: String) -> Double? {
        switch servingUnit.trimmingCharacters(in: .whitespaces).lowercased() {
        case "ml": return 1
        case "fl oz": return millilitersPerFluidOunce
        default: return nil
        }
    }

    /// The volume of a drink entry, in milliliters; nil for anything that is
    /// not one. Never for an entry that has a weight.
    static func milliliters(quantity: Double, servingUnit: String, amountGrams: Double?) -> Double? {
        guard amountGrams == nil, quantity.isFinite, quantity > 0,
              let size = milliliters(perUnit: servingUnit) else { return nil }
        return quantity * size
    }

    static func milliliters(of entry: FoodEntry) -> Double? {
        milliliters(quantity: entry.quantity, servingUnit: entry.servingUnit, amountGrams: entry.amountGrams)
    }

    /// What a backup writes as `amountMl`: whole hundredths, since the volume
    /// came from a typed figure and a long binary tail says nothing.
    static func backupMilliliters(of entry: FoodEntry) -> Double? {
        milliliters(of: entry).map { ($0 * 100).rounded() / 100 }
    }

    /// How much a file's `amountMl` and an `ext.ios` amount may differ and
    /// still be the same pour: backups round, and 12 fl oz is 354.88 ml.
    static let sameVolumeWithin = 0.5

    /// The amount a restored drink is logged in. `amountMl` is the volume, and
    /// the iPhone's own `quantity` and `servingUnit` are kept when they say the
    /// same volume (a drink logged as 12 fl oz comes back as 12 fl oz). A file
    /// from another build, or one an edit elsewhere has made disagree with its
    /// `ext.ios` copy, gets the milliliters as the amount: `amountMl` is the
    /// shared field, and a stale copy of this app's own must not outvote it.
    static func restoredAmount(amountMl: Double, quantity: Double, servingUnit: String) -> (quantity: Double, servingUnit: String) {
        if let size = milliliters(perUnit: servingUnit), quantity.isFinite, quantity > 0,
           abs(quantity * size - amountMl) <= sameVolumeWithin {
            return (quantity, servingUnit)
        }
        return (amountMl, "ml")
    }
}

/// What an amount is typed in: weight for food, volume for a drink listed per
/// 100 ml. Follows the person's g / oz choice either way (LIFT Android's rule).
struct AmountUnit: Equatable {
    let abbreviation: String
    /// Grams, or milliliters, in one of this unit.
    private let size: Double

    static func of(_ preferred: ServingUnit, perMilliliter: Bool) -> AmountUnit {
        guard perMilliliter else {
            return AmountUnit(abbreviation: preferred.abbreviation, size: preferred.toGrams(1))
        }
        return preferred == .ounces
            ? AmountUnit(abbreviation: "fl oz", size: DrinkAmount.millilitersPerFluidOunce)
            : AmountUnit(abbreviation: "ml", size: 1)
    }

    func toBase(_ typed: Double) -> Double { typed * size }
    func fromBase(_ amount: Double) -> Double { amount / size }
}
