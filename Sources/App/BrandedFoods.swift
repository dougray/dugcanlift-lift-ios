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

/// A name search's answer: the product and the code it is filed under, which is
/// `Barcode.normalised`, so a result and a scan of the same product are one food.
struct BrandedHit: Equatable {
    let code: String
    let product: BrandedProduct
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
/// `products`, `brands` and `meta` answer a barcode. The file's `search` table
/// (FTS5, contentless, `detail=none`) answers a name: it says which codes match
/// and nothing else, so `search` reads figures from `products` like `find` does.
///
/// The system's SQLite, and this app's own file: not LiftKit's `LiftReference`,
/// so Coach carries none of it.
///
/// Safe to call from any thread: the handle is opened `SQLITE_OPEN_FULLMUTEX`
/// and every statement lives and dies inside one call.
final class BrandedFoods: @unchecked Sendable {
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

    /// The columns of a product, in the order `product(_:from:)` reads them.
    private static let productColumns = """
    p.name, b.name, p.kcal, p.protein, p.carbs, p.fat, p.fiber, p.satfat, p.sugar,
    p.sodium, p.serving, p.ml
    """

    func find(_ barcode: Barcode) -> BrandedProduct? {
        guard let code = Int64(barcode.normalised) else { return nil }
        let sql = """
        SELECT \(Self.productColumns)
        FROM products p LEFT JOIN brands b ON b.id = p.brand WHERE p.code = ?
        """
        return Self.first(db, sql, bind: code) { Self.product($0, from: 0) } ?? nil
    }

    /// The most products a name search returns.
    static let searchLimit = 30

    /// Products whose name or brand has every word typed, the last as a
    /// prefix: "greek yog" finds "Greek yogurt". Best match first (`bm25`),
    /// then the shorter name, then the code, so the same text always gives the
    /// same list. Nothing typed that FTS5 can use, or anything SQLite refuses,
    /// is an empty list and never a throw: this runs on whatever a person
    /// types. See `FoodNameQuery` for what reaches the engine.
    func search(_ typed: String, limit: Int = BrandedFoods.searchLimit) -> [BrandedHit] {
        guard limit > 0, let match = FoodNameQuery.ftsMatch(typed) else { return [] }
        let sql = """
        SELECT s.rowid, \(Self.productColumns)
        FROM search s
        JOIN products p ON p.code = s.rowid
        LEFT JOIN brands b ON b.id = p.brand
        WHERE search MATCH ?
        ORDER BY bm25(search), length(p.name), p.code
        LIMIT ?
        """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement,
              sqlite3_bind_text(statement, 1, match, -1, Self.transient) == SQLITE_OK,
              sqlite3_bind_int64(statement, 2, Int64(limit)) == SQLITE_OK
        else { return [] }
        var hits: [BrandedHit] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let product = Self.product(statement, from: 1) else { continue }
            hits.append(BrandedHit(code: String(sqlite3_column_int64(statement, 0)), product: product))
        }
        return hits
    }

    /// A product from the row's columns starting at `first`; nil when its name
    /// or one of the four figures every product has is missing.
    private static func product(_ row: OpaquePointer, from first: Int32) -> BrandedProduct? {
        func at(_ offset: Int32) -> Int32 { first + offset }
        guard let name = text(row, at(0)),
              let calories = tenths(row, at(2)), let protein = tenths(row, at(3)),
              let carbs = tenths(row, at(4)), let fat = tenths(row, at(5))
        else { return nil }
        return BrandedProduct(
            name: name,
            brand: text(row, at(1)),
            per100: NutritionFacts(calories: calories, proteinG: protein, carbsG: carbs, fatG: fat,
                                   fiberG: tenths(row, at(6)), sugarG: tenths(row, at(8)),
                                   sodiumMg: tenths(row, at(9)), saturatedFatG: tenths(row, at(7))),
            serving: tenths(row, at(10)),
            perMilliliter: sqlite3_column_int(row, at(11)) == 1
        )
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

    /// SQLite copies the bound text before `sqlite3_bind_text` returns.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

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
