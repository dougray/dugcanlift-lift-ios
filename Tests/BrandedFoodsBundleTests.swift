import CryptoKit
import XCTest
@testable import Lift

/// What the app actually ships: the database `Resources/branded-foods.json`
/// names, in the iPhone app and nowhere else (in-house programme, project 2,
/// "How each consumer fetches and verifies it").
final class BrandedFoodsBundleTests: XCTestCase {

    private struct Manifest: Decodable {
        struct File: Decodable { let file: String; let bytes: Int; let sha256: String }
        let format: Int
        let released: String
        let db: File
    }

    private static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func manifest() throws -> Manifest {
        let url = Self.root.appendingPathComponent("Resources/branded-foods.json")
        return try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
    }

    func testTheBundledDatabaseIsTheOneTheManifestNames() throws {
        let expected = try manifest()
        XCTAssertEqual(expected.format, 1)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "branded-foods", withExtension: "db"),
                                "the app bundle has no barcode database: run make foods")
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        XCTAssertEqual(data.count, expected.db.bytes)
        XCTAssertEqual(sha256(data), expected.db.sha256)
    }

    /// 47 MB, and only the app looks a barcode up.
    func testNoOtherBundleCarriesTheDatabase() throws {
        let app = Bundle.main.bundleURL
        let found = (FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? [])
            // This test bundle sits in PlugIns/ inside the host app.
            .filter { $0.lastPathComponent == "branded-foods.db" }
            .map { $0.resolvingSymlinksInPath().path }
        XCTAssertEqual(found, [app.appendingPathComponent("branded-foods.db").resolvingSymlinksInPath().path])
        XCTAssertNil(Bundle(for: Self.self).url(forResource: "branded-foods", withExtension: "db"))
    }

    func testProjectYmlListsTheDatabaseForTheAppAlone() throws {
        let yml = try String(contentsOf: Self.root.appendingPathComponent("project.yml"), encoding: .utf8)
        let blocks = MapTargetsTests.targetBlocks(in: yml)
        for (name, block) in blocks {
            let listed = block.components(separatedBy: "\n")
                .contains { $0.trimmingCharacters(in: .whitespaces) == "- path: Resources/BrandedFoods/branded-foods.db" }
            XCTAssertEqual(listed, name == "Lift", name)
        }
    }

    /// A build phase's status is its last command's, so a `touch` on a line of
    /// its own would pass a database that failed the check.
    func testTheBuildStopsOnADatabaseThatFailsTheCheck() throws {
        let yml = try String(contentsOf: Self.root.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(yml.contains(#""$SRCROOT/Scripts/branded-foods.sh" verify && touch "$SCRIPT_OUTPUT_FILE_0""#))
    }

    /// The reading rules' fixture is the kit's bytes, as the other builds hold it.
    func testTheBarcodeFixtureIsTheKitsBytes() throws {
        let bundle = Bundle(for: Self.self)
        let fixture = try XCTUnwrap(bundle.url(forResource: "barcodes", withExtension: "json"))
        let checksum = try XCTUnwrap(bundle.url(forResource: "barcodes", withExtension: "sha256"))
        XCTAssertEqual(sha256(try Data(contentsOf: fixture)),
                       try String(contentsOf: checksum, encoding: .utf8)
                           .trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
