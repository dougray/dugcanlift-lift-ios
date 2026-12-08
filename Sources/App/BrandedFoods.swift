import Foundation
import LiftCore
import SQLite3

/// A product from the bundled database. `per100` is per 100 g, or per 100 ml
/// when `perMilliliter`; `serving` is in the same unit.
struct BrandedProduct: Equatable {
    let name: String
    let brand: String?
    let per100: NutritionFacts
    let serving: Double?
    let perMilliliter: Bool
}

/// USDA's branded foods, bundled with the app (dugcanlift-kit data/README.md,
/// "Branded foods", format 1). The barcode is the primary key, figures are
/// stored in tenths, and NULL is "not stated", never zero.
///
/// Opened in place and `immutable`: the file is part of the signed app, so
/// SQLite takes no lock and writes no journal, and nothing is copied. A lookup
/// is one descent of one B-tree, a few page reads, which is why it is called
/// straight from the screen rather than from a background task.
///
/// Anything wrong with the file -- missing, not this database, a newer format,
/// damaged -- answers nil, and the code then reads as one LIFT does not know.
///
/// Only `products`, `brands` and `meta` are read. The file's `search` table is
/// for name search, which is not built.
///
/// The system's SQLite, and this app's own file: not LiftKit's `LiftReference`,
/// so Coach carries none of it.
final class BrandedFoods {
    /// The database in the app bundle; nil if it cannot be read.
    static let bundled: BrandedFoods? = Bundle.main
        .url(forResource: "branded-foods", withExtension: "db")
        .flatMap { BrandedFoods(url: $0) }

    /// "LIFT".
    private static let applicationID = 0x4C494654
    private static let format = 1

    private let db: OpaquePointer
    /// The USDA release the figures are from, "2026-10-29", for the source line.
    let released: String

    init?(url: URL) {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.absoluteString + "?immutable=1", &handle, flags, nil) == SQLITE_OK,
              let handle,
              Self.first(handle, "PRAGMA application_id", { sqlite3_column_int64($0, 0) }) == Int64(Self.applicationID),
              Self.first(handle, "PRAGMA user_version", { sqlite3_column_int64($0, 0) }) == Int64(Self.format),
              let released = Self.first(handle, "SELECT value FROM meta WHERE key = 'released'", { Self.text($0, 0) }) ?? nil
        else {
            sqlite3_close(handle)
            return nil
        }
        self.db = handle
        self.released = released
    }

    deinit { sqlite3_close(db) }

    func find(_ barcode: Barcode) -> BrandedProduct? {
        guard let code = Int64(barcode.normalised) else { return nil }
        let sql = """
        SELECT p.name, b.name, p.kcal, p.protein, p.carbs, p.fat, p.fiber, p.satfat, p.sugar,
               p.sodium, p.serving, p.ml
        FROM products p LEFT JOIN brands b ON b.id = p.brand WHERE p.code = ?
        """
        return Self.first(db, sql, bind: code) { row -> BrandedProduct? in
            guard let name = Self.text(row, 0),
                  let calories = Self.tenths(row, 2), let protein = Self.tenths(row, 3),
                  let carbs = Self.tenths(row, 4), let fat = Self.tenths(row, 5)
            else { return nil }
            return BrandedProduct(
                name: name,
                brand: Self.text(row, 1),
                per100: NutritionFacts(calories: calories, proteinG: protein, carbsG: carbs, fatG: fat,
                                       fiberG: Self.tenths(row, 6), sugarG: Self.tenths(row, 8),
                                       sodiumMg: Self.tenths(row, 9), saturatedFatG: Self.tenths(row, 7)),
                serving: Self.tenths(row, 10),
                perMilliliter: sqlite3_column_int(row, 11) == 1
            )
        } ?? nil
    }

    // MARK: SQLite

    /// The first row of a query, or nil when there is none or SQLite refuses.
    private static func first<T>(_ db: OpaquePointer, _ sql: String, bind: Int64? = nil,
                                 _ read: (OpaquePointer) -> T) -> T? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        if let bind, sqlite3_bind_int64(statement, 1, bind) != SQLITE_OK { return nil }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return read(statement)
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }

    private static func tenths(_ row: OpaquePointer, _ column: Int32) -> Double? {
        guard sqlite3_column_type(row, column) != SQLITE_NULL else { return nil }
        return Double(sqlite3_column_int64(row, column)) / 10
    }
}

/// What is said about the bundled database.
enum BrandedFoodWords {
    /// USDA's suggested citation (the data is CC0). A citation, so not translated.
    static let citation = "U.S. Department of Agriculture, Agricultural Research Service. FoodData Central, 2026. fdc.nal.usda.gov."

    /// Shown on every bundled product: where the numbers are from and how old
    /// they are. The words are LIFT Android's.
    static func sourceLine(released: String, locale: Locale = .current) -> String {
        String(localized: "USDA branded foods, \(monthAndYear(released, locale: locale))")
    }

    /// "2026-10-29" as "October 2026", in the reader's locale. The release is
    /// known by its month; the day adds nothing.
    static func monthAndYear(_ day: String, locale: Locale = .current) -> String {
        let utc = TimeZone(identifier: "UTC")
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = utc
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: day) else { return day }
        let printer = DateFormatter()
        printer.locale = locale
        printer.timeZone = utc
        printer.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return printer.string(from: date)
    }
}
