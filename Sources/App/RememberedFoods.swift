import Foundation
import SwiftData
import LiftCore

/// The one place remembered foods are read and written, so the scanner, the
/// form, Edit and Forget, backups and the ref resolver agree.
@MainActor
enum RememberedFoods {
    static func find(code: String, in context: ModelContext) -> RememberedFood? {
        var descriptor = FetchDescriptor<RememberedFood>(predicate: #Predicate { $0.code == code })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Upserts. A correction keeps when it was first remembered and moves
    /// `updatedAt`, which is what a backup's newest-wins merge compares.
    /// `brand` and `servingGrams` come with a bundled product being corrected;
    /// nil leaves what is already remembered.
    @discardableResult
    static func remember(code: String, name: String, brand: String? = nil, per100g: NutritionFacts,
                         servingGrams: Double? = nil,
                         in context: ModelContext, now: Date = .now) -> RememberedFood {
        if let existing = find(code: code, in: context) {
            existing.name = name
            if let brand { existing.brand = brand }
            if let servingGrams { existing.servingGrams = servingGrams }
            existing.per100g = per100g
            existing.updatedAt = now
            try? context.save()
            return existing
        }
        let food = RememberedFood(code: code, name: name, brand: brand, per100g: per100g,
                                  servingGrams: servingGrams, rememberedAt: now, updatedAt: now)
        context.insert(food)
        try? context.save()
        return food
    }

    /// Entries already logged keep their name and nutrition: they are stored
    /// on the entry itself.
    static func forget(code: String, in context: ModelContext) {
        guard let food = find(code: code, in: context) else { return }
        context.delete(food)
        try? context.save()
    }
}

/// What a scanned or typed code turns out to be.
@MainActor
enum BarcodeLookup {
    enum Outcome: Equatable {
        case remembered(LoggableFood)
        /// From the bundled USDA database.
        case branded(LoggableFood)
        case unknown(Barcode)
        case didNotScanCleanly
    }

    /// A code that read cleanly and that nothing knows: said the same way
    /// after a scan and under a typed code.
    nonisolated static let notFoundMessage = String(localized: "LIFT doesn't know this barcode yet. Enter it once and LIFT will remember it.")

    /// The person's remembered food first, then the bundled USDA database,
    /// then unknown ("enter it once"). Everything is on the phone: a barcode
    /// is never sent anywhere.
    static func look(up raw: String, symbology: BarcodeSymbology?, in context: ModelContext,
                     branded: BrandedFoods? = BrandedFoods.bundled) -> Outcome {
        switch Barcode.read(raw, symbology: symbology) {
        case .failure: return .didNotScanCleanly
        case .success(let code):
            if let food = RememberedFoods.find(code: code.normalised, in: context) {
                return .remembered(LoggableFood(remembered: food))
            }
            if let branded, let product = branded.find(code) {
                return .branded(LoggableFood(branded: product, barcode: code, released: branded.released))
            }
            return .unknown(code)
        }
    }
}
