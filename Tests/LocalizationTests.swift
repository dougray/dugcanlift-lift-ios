import XCTest

/// Spanish (LIFT superproject, `docs/superpowers/specs/2026-12-05-languages-design.md`).
///
/// Every user-facing string lives in a String Catalog, one per target:
/// `Sources/App` (the app and `Sources/Shared`), `Sources/Widgets`,
/// `Sources/ShareExtension` and `Watch/LiftWatch`, plus `InfoPlist.xcstrings`
/// for the permission prompts. Xcode warns about a missing translation but
/// builds anyway, so this reads the catalogs themselves and fails on a key with
/// no Spanish entry, or one whose placeholders do not match the English.
///
/// The scheme's test action runs in English (`language: en` in project.yml),
/// so every other test reads the screens exactly as they were before.
final class LocalizationTests: XCTestCase {

    static let catalogs = [
        "Sources/App/Localizable.xcstrings",
        "Sources/App/InfoPlist.xcstrings",
        "Sources/Widgets/Localizable.xcstrings",
        "Sources/ShareExtension/Localizable.xcstrings",
        "Watch/LiftWatch/Localizable.xcstrings",
        "Watch/LiftWatch/InfoPlist.xcstrings",
        "Watch/LiftWatchWidgets/Localizable.xcstrings",
    ]

    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The format specifiers in a string, by position, so "%1$@ de %2$lld"
    /// matches "%@ of %lld" and a dropped or retyped one does not.
    static func specifiers(_ text: String) -> [Int: String] {
        let pattern = try! NSRegularExpression(pattern: "%(?:(\\d+)\\$)?(lld|ld|d|@|\\.\\d+f|f|%)")
        var out: [Int: String] = [:]
        var next = 0
        let range = NSRange(text.startIndex..., in: text)
        for match in pattern.matches(in: text, range: range) {
            let type = String(text[Range(match.range(at: 2), in: text)!])
            if type == "%" { continue }
            next += 1
            if let r = Range(match.range(at: 1), in: text), let position = Int(text[r]) {
                out[position] = type
            } else {
                out[next] = type
            }
        }
        return out
    }

    /// Every Spanish value a localization holds: the plain one, or each plural form.
    static func values(_ localization: [String: Any]) -> [String] {
        if let unit = localization["stringUnit"] as? [String: Any], let value = unit["value"] as? String {
            return [value]
        }
        guard let variations = localization["variations"] as? [String: Any],
              let plural = variations["plural"] as? [String: Any] else { return [] }
        return plural.values.compactMap {
            (($0 as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        }
    }

    func testEveryKeyHasASpanishEntry() throws {
        var problems: [String] = []
        var checked = 0
        for path in Self.catalogs {
            let data = try Data(contentsOf: Self.root.appendingPathComponent(path))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(json["sourceLanguage"] as? String, "en", path)
            let strings = try XCTUnwrap(json["strings"] as? [String: [String: Any]])
            for (key, entry) in strings {
                if entry["shouldTranslate"] as? Bool == false { continue }
                if entry["extractionState"] as? String == "stale" { continue }
                checked += 1
                let localizations = entry["localizations"] as? [String: Any] ?? [:]
                guard let es = localizations["es"] as? [String: Any] else {
                    problems.append("\(path): no Spanish for \(key)")
                    continue
                }
                let spanish = Self.values(es)
                if spanish.isEmpty || spanish.contains(where: { $0.isEmpty }) {
                    problems.append("\(path): empty Spanish for \(key)")
                }
                // An Info.plist key is the plist key, so compare with the English value.
                let english = (localizations["en"] as? [String: Any]).map(Self.values)?.first ?? key
                let expected = Self.specifiers(english)
                // A piece joined onto other text keeps the space that joins it.
                for value in spanish where value.hasPrefix(" ") != english.hasPrefix(" ")
                    || value.hasSuffix(" ") != english.hasSuffix(" ") {
                    problems.append("\(path): spacing differs for \(key): \(value)")
                }
                for value in spanish where Self.specifiers(value) != expected {
                    // A plural's "one" form may spell its count out; it still has the rest.
                    if es["variations"] != nil,
                       Self.specifiers(value).values.sorted() == expected.values.sorted() { continue }
                    problems.append("\(path): placeholders differ for \(key): \(value)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 1000)
        XCTAssertEqual(problems, [])
    }

    /// `Text(verbatim:)` shows its literal in every language, so it is for names
    /// and pasted code, never a sentence. A sentence that must not be read as
    /// Markdown goes through `String(localized:)` inside it. A literal joined to
    /// something with `+` is a `String`, so `Text` shows it in English too:
    /// interpolate instead.
    func testNoSentenceBypassesTheCatalog() throws {
        let patterns = try [
            #"Text\(verbatim: "[^"\\]*[A-Za-z]+ [A-Za-z]+"#,
            #"Text\("[^"]*[A-Za-z][^"]*"\s*\+"#,
        ].map { try NSRegularExpression(pattern: $0) }
        var found: [String] = []
        var read = 0
        for folder in ["Sources", "Watch/LiftWatch", "Watch/FaceShared", "Watch/LiftWatchWidgets"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(
                at: Self.root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                read += 1
                let source = try String(contentsOf: file, encoding: .utf8)
                let all = NSRange(source.startIndex..., in: source)
                if patterns.contains(where: { $0.firstMatch(in: source, range: all) != nil }) {
                    found.append(file.lastPathComponent)
                }
            }
        }
        XCTAssertGreaterThan(read, 50)
        XCTAssertEqual(found, [])
    }

    /// The app bundle carries a Spanish table, and a screen's words come out of it.
    func testATabTitleReadsInSpanish() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "es", ofType: "lproj"))
        let spanish = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(spanish.localizedString(forKey: "Train", value: nil, table: nil), "Entrenar")
        XCTAssertEqual(spanish.localizedString(forKey: "Shopping list", value: nil, table: nil),
                       "Lista de compras")
    }

    func testPluralsReadInBothLanguages() throws {
        // English, as the test scheme runs: one set is "1 set", never "1 sets".
        XCTAssertEqual(String(localized: "\(1) sets"), "1 set")
        XCTAssertEqual(String(localized: "\(3) sets"), "3 sets")

        let path = try XCTUnwrap(Bundle.main.path(forResource: "es", ofType: "lproj"))
        let spanish = try XCTUnwrap(Bundle(path: path))
        let format = spanish.localizedString(forKey: "%lld sets", value: nil, table: nil)
        XCTAssertEqual(String.localizedStringWithFormat(format, 1), "1 serie")
        XCTAssertEqual(String.localizedStringWithFormat(format, 3), "3 series")
    }
}
