import XCTest
import LiftCore
@testable import Lift

/// Cook mode on LIFT iPhone: one owner of the screen hold, the words, and the
/// kit's paging and scaling as the screen uses them.
@MainActor
final class CookModeTests: XCTestCase {

    // MARK: The screen hold

    func testClosingCookModeKeepsALiveSessionsHold() {
        var screenOn = false
        let hold = ScreenHold { screenOn = $0 }
        hold.set(.liveSession, holding: true)
        hold.set(.cookMode, holding: true)
        hold.set(.cookMode, holding: false)
        XCTAssertTrue(screenOn, "a session between sets must not let the phone sleep")
        XCTAssertTrue(hold.isHolding)
    }

    func testEndingTheSessionKeepsCookModesHold() {
        var screenOn = false
        let hold = ScreenHold { screenOn = $0 }
        hold.set(.cookMode, holding: true)
        hold.set(.liveSession, holding: true)
        hold.set(.liveSession, holding: false)
        XCTAssertTrue(screenOn)
    }

    func testHoldReleasesWhenNoReasonRemains() {
        var screenOn = true
        let hold = ScreenHold { screenOn = $0 }
        hold.set(.cookMode, holding: true)
        hold.set(.cookMode, holding: false)
        XCTAssertFalse(screenOn)
        hold.set(.liveSession, holding: false)
        XCTAssertFalse(screenOn, "releasing what was never held holds nothing")
    }

    /// The one writer: nothing else in the app touches the idle timer.
    func testOnlyScreenHoldWritesTheIdleTimer() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty)
        for file in files where file.lastPathComponent != "ScreenHold.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            let writes = text.components(separatedBy: "\n").filter {
                $0.contains("isIdleTimerDisabled =") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
            }
            XCTAssertTrue(writes.isEmpty, "\(file.lastPathComponent) writes isIdleTimerDisabled")
        }
    }

    // MARK: The words

    func testTheWords() {
        XCTAssertEqual(CookModeWords.cook, "Cook")
        XCTAssertEqual(CookModeWords.back, "Back")
        XCTAssertEqual(CookModeWords.next, "Next")
        XCTAssertEqual(CookModeWords.ingredients, "Ingredients")
        XCTAssertEqual(CookModeWords.edit, "Edit")
        XCTAssertEqual(CookModeWords.done, "Done")
        XCTAssertEqual(CookModeWords.servingFewer, "One serving fewer")
        XCTAssertEqual(CookModeWords.servingMore, "One serving more")
        XCTAssertEqual(CookMode.noSteps, "This recipe has no steps yet.")
        var mode = CookMode(steps: ["a", "b", "c", "d", "e", "f", "g", "h"], recipeServings: 2)
        mode.next(); mode.next()
        XCTAssertEqual(mode.stepLabel, "Step 3 of 8")
    }

    // MARK: The kit's rules, as the screen uses them

    func testNextStopsAtTheLastStep() {
        var mode = CookMode(steps: ["Boil", " ", "Drain"], recipeServings: 2)
        XCTAssertEqual(mode.steps, ["Boil", "Drain"], "a blank step is dropped")
        XCTAssertFalse(mode.canGoBack)
        mode.next()
        XCTAssertFalse(mode.canGoNext)
        mode.next()
        XCTAssertEqual(mode.stepLabel, "Step 2 of 2", "no wrap")
    }

    func testZeroServingsRecipeScalesAsOne() {
        var mode = CookMode(steps: [], recipeServings: 0)
        XCTAssertEqual(mode.servings, 1)
        XCTAssertEqual(mode.factor, 1)
        mode.stepServings(by: -1)
        XCTAssertEqual(mode.servings, 1, "the floor is one")
        XCTAssertFalse(mode.hasSteps)
    }

    func testScaledLinesAndUnscaledSteps() {
        let lines = ["4 cups rice", "Salt to taste"].enumerated().map {
            IngredientParser.parse($0.element, sortOrder: $0.offset)
        }
        var mode = CookMode(steps: ["Cook 4 cups of rice"], recipeServings: 4)
        mode.stepServings(by: -1); mode.stepServings(by: -1)
        XCTAssertEqual(mode.ingredientLines(lines), ["2 cups rice", "Salt to taste"])
        XCTAssertEqual(mode.steps, ["Cook 4 cups of rice"], "numbers in a step never scale")
    }
}
