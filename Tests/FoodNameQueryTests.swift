import XCTest
@testable import Lift

/// What a typed food name becomes before it reaches the database's FTS5 table:
/// words, quoted, the last a prefix, and never a piece of FTS5's own syntax.
final class FoodNameQueryTests: XCTestCase {

    func testEveryWordIsQuotedAndTheLastIsAPrefix() {
        XCTAssertEqual(FoodNameQuery.ftsMatch("greek yog"), "\"greek\" \"yog\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("  Coca-Cola  "), "\"Coca\" \"Cola\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("pringles"), "\"pringles\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("ab"), "\"ab\"*")
    }

    /// The tokenizer splits "M&M's" into m, m and s; one quoted string holding
    /// all three would be a phrase, which a `detail=none` table refuses.
    func testPunctuationSplitsWordsWhereTheTokenizerDoes() {
        XCTAssertEqual(FoodNameQuery.words("M&M's"), ["M", "M", "s"])
        XCTAssertEqual(FoodNameQuery.words("half-and-half"), ["half", "and", "half"])
        XCTAssertEqual(FoodNameQuery.words("2% milk"), ["2", "milk"])
        XCTAssertEqual(FoodNameQuery.words("café crème"), ["café", "crème"])
        // "e" and a combining accent are one letter, however they were typed.
        XCTAssertEqual(FoodNameQuery.words("cafe\u{0301}"), ["café"])
    }

    func testNothingToSearchIsNil() {
        for typed in ["", " ", "\n", "a", " a ", "\"", "\"\"", "***", "()", "-", "&&", "\u{0301}", "\u{0}"] {
            XCTAssertNil(FoodNameQuery.ftsMatch(typed), "\(typed.debugDescription)")
        }
        // One letter is too broad on its own, but not beside another word.
        XCTAssertEqual(FoodNameQuery.ftsMatch("vitamin d"), "\"vitamin\" \"d\"*")
    }

    /// FTS5's operators and punctuation are only ever words or nothing.
    func testSyntaxIsNeverPassedThrough() {
        XCTAssertEqual(FoodNameQuery.ftsMatch("cola OR water"), "\"cola\" \"OR\" \"water\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("AND"), "\"AND\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("NOT cola"), "\"NOT\" \"cola\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("NEAR(cola water, 3)"), "\"NEAR\" \"cola\" \"water\" \"3\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("cola:"), "\"cola\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("^cola"), "\"cola\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("-cola"), "\"cola\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("co*la"), "\"co\" \"la\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("\"cola\" \"water"), "\"cola\" \"water\"*")
        XCTAssertEqual(FoodNameQuery.ftsMatch("'; DROP TABLE products;--"), "\"DROP\" \"TABLE\" \"products\"*")
        for typed in ["cola OR water", "\"", "(((", "a\"b", "col*", "x:y", "NEAR("] {
            let match = FoodNameQuery.ftsMatch(typed) ?? ""
            // Outside the quoted words only spaces and the one trailing star.
            let outside = match.replacingOccurrences(of: "\"[^\"]*\"", with: "", options: .regularExpression)
            XCTAssertTrue(outside.allSatisfy { $0 == " " || $0 == "*" }, "\(typed.debugDescription) -> \(match)")
            XCTAssertLessThanOrEqual(match.filter { $0 == "*" }.count, 1)
        }
    }

    func testLongInputIsBounded() {
        let words = (1...20).map { "word\($0)" }.joined(separator: " ")
        let kept = FoodNameQuery.words(words)
        XCTAssertEqual(kept.count, FoodNameQuery.maxWords)
        XCTAssertEqual(kept.last, "word20", "the word being typed is never the one dropped")
        XCTAssertEqual(kept.first, "word1")
        let long = FoodNameQuery.words(String(repeating: "x", count: 5000))
        XCTAssertEqual(long.map(\.count), [FoodNameQuery.longestWord])
    }

    // MARK: Matching a food that is not in the table

    func testRememberedFoodsAreMatchedByTheSameWords() {
        XCTAssertTrue(FoodNameQuery.matches("greek yog", in: "Greek yogurt Chobani"))
        XCTAssertTrue(FoodNameQuery.matches("chobani greek", in: "Greek yogurt Chobani"), "any order")
        XCTAssertTrue(FoodNameQuery.matches("CAFE", in: "Café mocha"), "case and accents are folded")
        XCTAssertTrue(FoodNameQuery.matches("café", in: "Cafe latte"))
        XCTAssertFalse(FoodNameQuery.matches("gre yogurt", in: "Greek yogurt"),
                       "only the last word is a prefix, as in the table")
        XCTAssertFalse(FoodNameQuery.matches("greek cheese", in: "Greek yogurt"))
        XCTAssertFalse(FoodNameQuery.matches("", in: "Greek yogurt"))
        XCTAssertFalse(FoodNameQuery.matches("g", in: "Greek yogurt"))
        XCTAssertFalse(FoodNameQuery.matches("\"", in: "Greek yogurt"))
    }
}
