import XCTest
@testable import LiftFace

/// Every word the face can say has a Spanish entry in every catalog that
/// carries it. The catalogs live beside the app and the extension, not in
/// this package (a package with no resources has no bundle of its own), so
/// the test reads them from the source tree, as `SchemaConformanceTests`
/// reads the contracts.
final class FaceWordsCatalogTests: XCTestCase {
    private static let watch = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // LiftFaceTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // LiftWatchKit
        .deletingLastPathComponent()   // Watch

    private func strings(in relativePath: String) throws -> [String: Any]? {
        let url = Self.watch.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return json?["strings"] as? [String: Any]
    }

    func testEveryFaceWordHasASpanishEntryInEachCatalogThatCarriesIt() throws {
        let app = try XCTUnwrap(strings(in: "LiftWatch/Localizable.xcstrings"), "the watch app's catalog")
        let catalogs = [("LiftWatch", app)] + (try strings(in: "LiftWatchWidgets/Localizable.xcstrings"))
            .map { [("LiftWatchWidgets", $0)] }.orEmpty
        for (name, catalog) in catalogs {
            for key in FaceWords.all {
                let entry = try XCTUnwrap(catalog[key] as? [String: Any], "\(name): no entry for \(key)")
                let es = (((entry["localizations"] as? [String: Any])?["es"] as? [String: Any])?["stringUnit"]
                          as? [String: Any])?["value"] as? String
                XCTAssertFalse((es ?? "").isEmpty, "\(name): no Spanish for \(key)")
                let state = (((entry["localizations"] as? [String: Any])?["es"] as? [String: Any])?["stringUnit"]
                             as? [String: Any])?["state"] as? String
                XCTAssertEqual(state, "needs_review", "\(name): \(key) must stay needs_review until a tester reviews it")
            }
        }
    }

    func testTheKeysAreUnique() {
        XCTAssertEqual(Set(FaceWords.all).count, FaceWords.all.count)
    }
}

private extension Optional where Wrapped == [(String, [String: Any])] {
    var orEmpty: [(String, [String: Any])] { self ?? [] }
}
