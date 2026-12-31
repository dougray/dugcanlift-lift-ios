import XCTest
@testable import Lift

/// LIFT Face's two watch targets, read from `project.yml` the way
/// `MapTargetsTests` reads the phone's. The complication extension must stay
/// small and carry nothing it has no use for: no food library, no HealthKit.
final class FaceTargetsTests: XCTestCase {

    private static let watchGroup = "group.com.dugcanlift.watch"
    private static let phoneGroup = "group.com.dugcanlift.lift"

    private func yml() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
    }

    private func targets() throws -> [String: String] {
        MapTargetsTests.targetBlocks(in: try yml())
    }

    private func products(_ block: String) -> [String] {
        block.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "#.*", with: "", options: .regularExpression) }
            .compactMap { line -> String? in
                let t = line.trimmingCharacters(in: .whitespaces)
                return t.hasPrefix("product:") ? String(t.dropFirst("product:".count)).trimmingCharacters(in: .whitespaces) : nil
            }
    }

    private func uncommented(_ block: String) -> String {
        block.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "#.*", with: "", options: .regularExpression) }
            .joined(separator: "\n")
    }

    func testTheExtensionLinksOnlyTheFaceAndTheWireTypes() throws {
        let block = try XCTUnwrap(targets()["LiftWatchWidgets"], "no LiftWatchWidgets target")
        // `LiftKit` carries the food library; a complication has no use for it.
        XCTAssertEqual(Set(products(block)), ["LiftFace", "LiftSync"])
    }

    func testOnlyTheWatchAppEmbedsIt() throws {
        let found = try targets()
        for (name, block) in found {
            let embeds = uncommented(block).contains("target: LiftWatchWidgets")
            XCTAssertEqual(embeds, name == "LiftWatch", "\(name) embeds LiftWatchWidgets: \(embeds)")
        }
        let watch = uncommented(try XCTUnwrap(found["LiftWatch"]))
        let range = try XCTUnwrap(watch.range(of: "target: LiftWatchWidgets"))
        XCTAssertTrue(watch[range.upperBound...].prefix(80).contains("embed: true"))
    }

    func testBothWatchTargetsShareTheDesignsGroupAndNotThePhones() throws {
        let found = try targets()
        for name in ["LiftWatch", "LiftWatchWidgets"] {
            let block = uncommented(try XCTUnwrap(found[name], "no \(name) target"))
            XCTAssertTrue(block.contains(Self.watchGroup), "\(name) is missing \(Self.watchGroup)")
            XCTAssertFalse(block.contains(Self.phoneGroup), "\(name) must not share the phone's group")
        }
    }

    /// An embedded extension whose version differs from its container's fails
    /// App Store validation, so it sets none and takes the project's.
    func testTheExtensionSetsNoVersionOfItsOwn() throws {
        let block = uncommented(try XCTUnwrap(targets()["LiftWatchWidgets"]))
        XCTAssertNil(block.range(of: #"(?m)^\s+(MARKETING_VERSION|CURRENT_PROJECT_VERSION):"#, options: .regularExpression))
        XCTAssertTrue(block.contains("$(MARKETING_VERSION)"))
        XCTAssertTrue(block.contains("$(CURRENT_PROJECT_VERSION)"))
    }

    func testTheBundleIdIsAChildOfTheWatchApp() throws {
        func bundleID(_ block: String) -> String? {
            uncommented(block).components(separatedBy: "\n")
                .compactMap { line -> String? in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    return t.hasPrefix("PRODUCT_BUNDLE_IDENTIFIER:")
                        ? String(t.dropFirst("PRODUCT_BUNDLE_IDENTIFIER:".count)).trimmingCharacters(in: .whitespaces) : nil
                }.first
        }
        let found = try targets()
        let watch = try XCTUnwrap(bundleID(try XCTUnwrap(found["LiftWatch"])))
        let widgets = try XCTUnwrap(bundleID(try XCTUnwrap(found["LiftWatchWidgets"])))
        XCTAssertEqual(widgets, watch + ".widgets")
    }

    func testBothWatchTargetsHaveAFreeTeamVariant() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let found = try targets()
        for name in ["LiftWatch", "LiftWatchWidgets"] {
            let block = uncommented(try XCTUnwrap(found[name], "no \(name) target"))
            let expected = "FREE_TEAM_ENTITLEMENTS: Config/\(name.replacingOccurrences(of: "LiftWatchWidgets", with: "LiftWatchWidgets"))-free.entitlements"
            XCTAssertTrue(block.contains(expected), "\(name) has no \(expected)")
            let file = root.appendingPathComponent("Config/\(name)-free.entitlements")
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent) is not tracked")
        }
    }

    /// The gallery and the face picker ask for a snapshot in a preview, and a
    /// sample is right there. Outside a preview a snapshot is what the face is
    /// about to show, and system surfaces use it: a sample there is somebody
    /// else's calories on their wrist.
    func testASnapshotOutsideAPreviewIsTheRealDay() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for file in ["FaceProvider.swift", "LiftStepsWidget.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent("Watch/LiftWatchWidgets/\(file)"),
                                    encoding: .utf8)
            let start = try XCTUnwrap(source.range(of: "func getSnapshot"), "\(file) has no getSnapshot")
            let end = try XCTUnwrap(source.range(of: "func getTimeline"), "\(file) has no getTimeline")
            let body = String(source[start.lowerBound..<end.lowerBound])
            XCTAssertTrue(body.contains("context.isPreview"), "\(file): getSnapshot ignores isPreview")
            XCTAssertTrue(body.contains("Task"), "\(file): getSnapshot never reads the real day")
        }
    }
}
