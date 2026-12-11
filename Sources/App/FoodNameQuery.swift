import Foundation

/// What a typed food name becomes before it reaches the bundled database's
/// `search` table, and the same words matched in Swift against the foods a
/// person remembered, so the two sources agree about what "matches" means.
///
/// A value type with no view and no SQLite in it, for the reason `MacroFields`
/// is one: a rule living in a view's `@State` cannot be tested, and this one
/// decides whether junk typed into a search field can throw.
///
/// **Words, not syntax.** FTS5 has a query language (`"`, `*`, `AND`, `OR`,
/// `NOT`, `NEAR`, `-`, `^`, `:`, parentheses), and a person typing "m&m's" or
/// "AND" or `"` must never reach it. So the text is cut into words the way the
/// table's `unicode61` tokenizer cuts it -- letters, digits and the marks that
/// ride on them -- and each word is sent as a quoted string, which makes
/// `AND` an ordinary word and everything else gone. A quoted string that
/// tokenized to *two* words would be a phrase, and the table is `detail=none`,
/// which refuses phrases; cutting at the tokenizer's own boundaries is what
/// keeps every quoted string one token.
///
/// **The last word is a prefix**, as a person types ("greek yog"); every other
/// word is whole. All words must match, in any order.
enum FoodNameQuery {
    /// More words than this say nothing the first few did not, and each adds a
    /// term to the query.
    static let maxWords = 8
    /// A word longer than this is not a word anyone typed on purpose.
    static let longestWord = 40

    /// The words of `typed`, in order, as typed (case and accents kept).
    static func words(_ typed: String) -> [String] {
        var words: [String] = []
        var current = String.UnicodeScalarView()
        func finish() {
            // A run of marks alone ("\u{0301}") is not a word.
            if current.contains(where: { isLetterOrNumber($0) }) {
                words.append(String(String.UnicodeScalarView(current.prefix(longestWord))))
            }
            current = String.UnicodeScalarView()
        }
        // Composed form first, so "e" + combining accent is one letter.
        for scalar in typed.precomposedStringWithCanonicalMapping.unicodeScalars {
            if isWordScalar(scalar) { current.append(scalar) } else { finish() }
        }
        finish()
        guard words.count > maxWords else { return words }
        return Array(words.prefix(maxWords - 1)) + [words[words.count - 1]]
    }

    /// The `MATCH` argument for `typed`, or nil when there is nothing worth
    /// asking: no words, or one word of a single character, which would match
    /// a third of the file and rank none of it.
    static func ftsMatch(_ typed: String) -> String? {
        let words = words(typed)
        guard let last = words.last else { return nil }
        if words.count == 1 && last.unicodeScalars.count < 2 { return nil }
        // Quote characters cannot be in a word, so nothing needs escaping; the
        // doubling is the FTS5 rule, kept so that stays true if a word ever can.
        let quoted = words.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return (quoted.dropLast() + [quoted[quoted.count - 1] + "*"]).joined(separator: " ")
    }

    /// True when every word of `typed` is a word of `text`, the last as a
    /// prefix, ignoring case and accents: what the FTS5 table answers, for a
    /// food that is not in it. A name with nothing to search for matches nothing.
    static func matches(_ typed: String, in text: String) -> Bool {
        let wanted = words(typed).map(fold)
        guard let last = wanted.last, !(wanted.count == 1 && last.unicodeScalars.count < 2) else { return false }
        let have = words(text).map(fold)
        return wanted.dropLast().allSatisfy { have.contains($0) } && have.contains { $0.hasPrefix(last) }
    }

    private static func fold(_ word: String) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    /// What `unicode61` treats as part of a word: letters, numbers and private
    /// use, plus the marks that sit on a letter.
    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        if isLetterOrNumber(scalar) { return true }
        switch scalar.properties.generalCategory {
        case .privateUse, .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }
}
