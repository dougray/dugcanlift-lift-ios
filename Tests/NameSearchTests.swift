import XCTest
import SwiftData
import SQLite3
import LiftCore
@testable import Lift

/// Name search in the bundled branded database (the file's FTS5 `search`
/// table), and how its answers join the foods the person remembered.
@MainActor
final class NameSearchTests: XCTestCase {

    private func makeContext() -> ModelContext { ModelContext(LiftStore.makeContainer(inMemory: true)) }

    private func temporaryFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("names-\(UUID().uuidString).db")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private struct Row {
        let code: Int64
        let name: String
        let brand: String?
        var ml = 0
    }

    /// A small database in the real file's shape, FTS5 table included: the
    /// `search` row of a product is `name + " " + brand` under its code.
    private func sample(_ rows: [Row], searchTable: Bool = true) throws -> BrandedFoods {
        let url = temporaryFile()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var sql = """
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE brands (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
        CREATE TABLE products (code INTEGER PRIMARY KEY, name TEXT NOT NULL, brand INTEGER,
            kcal INTEGER NOT NULL, protein INTEGER NOT NULL, carbs INTEGER NOT NULL, fat INTEGER NOT NULL,
            fiber INTEGER, sugar INTEGER, satfat INTEGER, sodium INTEGER, serving INTEGER,
            ml INTEGER NOT NULL DEFAULT 0);
        INSERT INTO meta VALUES ('released','2026-10-29');
        """
        if searchTable {
            sql += """
            CREATE VIRTUAL TABLE search USING fts5(
                text, content='', detail=none, tokenize='unicode61 remove_diacritics 2');
            """
        }
        let brands = Array(Set(rows.compactMap(\.brand))).sorted()
        for (id, brand) in brands.enumerated() {
            sql += "INSERT INTO brands VALUES (\(id + 1), '\(brand.replacingOccurrences(of: "'", with: "''"))');\n"
        }
        for row in rows {
            let brandID = row.brand.flatMap { brands.firstIndex(of: $0) }.map { String($0 + 1) } ?? "NULL"
            let name = row.name.replacingOccurrences(of: "'", with: "''")
            sql += "INSERT INTO products VALUES (\(row.code), '\(name)', \(brandID), 1000, 50, 100, 20, NULL, NULL, NULL, NULL, NULL, \(row.ml));\n"
            if searchTable {
                let text = (row.name + " " + (row.brand ?? "")).replacingOccurrences(of: "'", with: "''")
                sql += "INSERT INTO search(rowid, text) VALUES (\(row.code), '\(text)');\n"
            }
        }
        sql += "PRAGMA application_id = \(0x4C494654); PRAGMA user_version = 1;"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return try XCTUnwrap(BrandedFoods(url: url))
    }

    private func names(_ hits: [BrandedHit]) -> [String] { hits.map(\.product.name) }

    // MARK: Ranking

    func testAPrefixOnTheLastWordFindsWhatIsBeingTyped() throws {
        let foods = try sample([
            Row(code: 1, name: "Greek yogurt", brand: "Chobani"),
            Row(code: 2, name: "Corn flakes", brand: "Acme"),
        ])
        XCTAssertEqual(names(foods.search("greek yog")), ["Greek yogurt"])
        XCTAssertEqual(names(foods.search("gree")), ["Greek yogurt"])
        XCTAssertEqual(names(foods.search("chob")), ["Greek yogurt"], "the brand is searched too")
        XCTAssertEqual(names(foods.search("yogurt greek")), ["Greek yogurt"], "any order")
        XCTAssertEqual(foods.search("yogurt").first?.product.brand, "Chobani")
        XCTAssertTrue(foods.search("gre yogurt").isEmpty, "only the last word is a prefix")
        XCTAssertTrue(foods.search("greek cheese").isEmpty, "every word must be there")
        XCTAssertTrue(foods.search("zebra").isEmpty)
    }

    func testBetterMatchesComeFirstThenTheShorterName() throws {
        let foods = try sample([
            // The fewer other words a product has, the better `bm25` ranks it.
            Row(code: 10, name: "Cola zero sugar caffeine free", brand: "Acme Beverage Company"),
            Row(code: 11, name: "Cola", brand: nil),
            // Same words in a different split: equal `bm25`, so the shorter name leads.
            Row(code: 20, name: "Spring water", brand: "Acme"),
            Row(code: 21, name: "Water", brand: "Acme Spring"),
        ])
        XCTAssertEqual(foods.search("cola").map(\.code), ["11", "10"])
        XCTAssertEqual(foods.search("spring water").map(\.code), ["21", "20"])
        XCTAssertEqual(foods.search("spring water"), foods.search("spring water"), "the same text, the same list")
    }

    func testTheListIsCappedAndTheCapCanBeAsked() throws {
        let rows = (1...80).map { Row(code: Int64($0), name: "Oat bar \($0)", brand: "Acme") }
        let foods = try sample(rows)
        XCTAssertEqual(foods.search("oat").count, BrandedFoods.searchLimit)
        XCTAssertEqual(foods.search("oat", limit: 5).count, 5)
        XCTAssertTrue(foods.search("oat", limit: 0).isEmpty)
    }

    func testCaseAndAccentsDoNotMatter() throws {
        let foods = try sample([Row(code: 1, name: "Café mocha", brand: nil),
                                Row(code: 2, name: "Cafe latte", brand: nil)])
        XCTAssertEqual(Set(foods.search("CAFE").map(\.code)), ["1", "2"])
        XCTAssertEqual(Set(foods.search("café").map(\.code)), ["1", "2"])
    }

    // MARK: Junk

    func testWhatIsTypedCanNeverThrowOrActAsSyntax() throws {
        let foods = try sample([Row(code: 1, name: "Cola", brand: nil),
                                Row(code: 2, name: "Water", brand: nil),
                                Row(code: 3, name: "M&M's", brand: "Mars")])
        let junk = ["", " ", "a", "\"", "\"\"", "'", "*", "()", "(((", "-", "AND", "OR", "NOT", "NEAR(", "NEAR(a b, 1)",
                    "cola:", "^cola", "col*", "co*la", "\u{0}", "\u{301}", "'; DROP TABLE products;--",
                    "\\", "{", "[]", "a\"b", String(repeating: "cola ", count: 500), String(repeating: "é", count: 10_000)]
        for typed in junk {
            _ = foods.search(typed)   // reaching the next line is the point
        }
        XCTAssertEqual(names(foods.search("col*")), ["Cola"], "the star is dropped, the prefix is the last word's")
        XCTAssertEqual(names(foods.search("\"cola")), ["Cola"])
        // `OR` and `NOT` are words here: an operator would have found Cola or Water.
        XCTAssertTrue(foods.search("cola OR water").isEmpty)
        XCTAssertTrue(foods.search("cola NOT water").isEmpty)
        XCTAssertEqual(names(foods.search("m&m's")), ["M&M's"])
        XCTAssertEqual(foods.search("cola").count, 1, "the table survived what was typed at it")
    }

    func testAFileWithNoSearchTableAnswersNothingAndStillReadsBarcodes() throws {
        let foods = try sample([Row(code: 4006381333931, name: "Cola", brand: nil, ml: 1)], searchTable: false)
        XCTAssertTrue(foods.search("cola").isEmpty)
        XCTAssertEqual(foods.find(try Barcode.read("4006381333931").get())?.name, "Cola")
    }

    // MARK: A result is the product a barcode gives

    func testAResultIsTheSameFoodItsBarcodeGives() throws {
        let foods = try sample([
            Row(code: 36000291452, name: "Corn flakes", brand: "Acme"),
            Row(code: 4006381333931, name: "Cola", brand: "Bubbly", ml: 1),
        ])
        let context = makeContext()
        for typed in ["corn fl", "cola"] {
            let hit = try XCTUnwrap(foods.search(typed).first)
            let byName = LoggableFood(branded: hit.product, code: hit.code, released: foods.released)
            let barcode = try Barcode.stored(hit.code).get()
            guard case .branded(let byCode) = BarcodeLookup.look(up: barcode.printed, symbology: nil,
                                                                   in: context, branded: foods)
            else { return XCTFail("\(typed): the code is not found") }
            XCTAssertEqual(byName, byCode, typed)
            XCTAssertEqual(byName.id, "barcode:" + hit.code)
        }
        let cola = LoggableFood(branded: try XCTUnwrap(foods.search("cola").first).product,
                                code: "4006381333931", released: foods.released)
        XCTAssertTrue(cola.perMilliliter, "a drink is asked for by volume")
        XCTAssertEqual(cola.amountUnit(.ounces).abbreviation, "fl oz")
        XCTAssertEqual(cola.sourceLine, BrandedFoodWords.sourceLine(released: "2026-10-29"))
        XCTAssertEqual(cola.brand, "Bubbly")
        XCTAssertFalse(cola.canCorrect)
        let entry = try XCTUnwrap(cola.makeEntry(typed: "12", unit: .ounces, meal: .lunch))
        XCTAssertNil(entry.amountGrams)
        XCTAssertEqual(entry.servingUnit, "fl oz")
    }

    // MARK: The foods the person remembered

    func testRememberedFoodsAreMatchedByNameAndBrandAndRankFirst() throws {
        let context = makeContext()
        let per100 = NutritionFacts(calories: 100, proteinG: 1, carbsG: 20, fatG: 1)
        RememberedFoods.remember(code: "36000291452", name: "Corn flakes", brand: "Mine", per100g: per100, in: context)
        RememberedFoods.remember(code: "111", name: "Oat bar", per100g: per100, in: context)
        RememberedFoods.remember(code: "222", name: "Granola clusters", brand: "Oat Co", per100g: per100, in: context)

        let mine = FoodNameSearch.remembered(matching: "oat", in: context)
        XCTAssertEqual(mine.map(\.name), ["Oat bar", "Granola clusters"], "the shorter name first")
        XCTAssertTrue(mine.allSatisfy { $0.rememberedCode != nil && $0.sourceLine == LoggableFood.rememberedLine })
        XCTAssertTrue(FoodNameSearch.remembered(matching: "", in: context).isEmpty)
        XCTAssertTrue(FoodNameSearch.remembered(matching: "\"", in: context).isEmpty)
        XCTAssertTrue(FoodNameSearch.remembered(matching: "o", in: context).isEmpty)

        let foods = try sample([
            Row(code: 36000291452, name: "Corn flakes", brand: "Acme"),
            Row(code: 5, name: "Corn flakes", brand: "Other"),
        ])
        let packaged = foods.search("corn flakes").map {
            LoggableFood(branded: $0.product, code: $0.code, released: foods.released)
        }
        XCTAssertEqual(packaged.count, 2)
        let all = FoodNameSearch.combine(remembered: FoodNameSearch.remembered(matching: "corn", in: context),
                                         branded: packaged)
        XCTAssertEqual(all.map(\.brand), ["Mine", "Other"],
                       "theirs first, and the product they remembered is not listed twice")
        XCTAssertEqual(all.first?.rememberedCode, "36000291452")
    }

    // MARK: The file the app ships

    func testTheBundledDatabaseAnswersByNameWithItsOwnProducts() throws {
        let foods = try XCTUnwrap(BrandedFoods.bundled, "run make foods")
        let hits = foods.search("pringles original")
        XCTAssertFalse(hits.isEmpty)
        XCTAssertLessThanOrEqual(hits.count, BrandedFoods.searchLimit)
        for hit in hits {
            // Every hit is what its own barcode says it is.
            let barcode = try Barcode.stored(hit.code).get()
            XCTAssertEqual(foods.find(barcode), hit.product, hit.code)
        }
        XCTAssertTrue(hits.contains { ($0.product.brand ?? "").localizedCaseInsensitiveContains("pringles") })

        let colas = foods.search("coca cola")
        XCTAssertTrue(colas.contains { $0.product.perMilliliter }, "a cola is a drink")
        XCTAssertTrue(foods.search("zzzzqqqq").isEmpty)
        // A two-letter prefix is the widest question the box can ask.
        XCTAssertEqual(foods.search("co").count, BrandedFoods.searchLimit)
    }
}
