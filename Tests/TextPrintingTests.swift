import XCTest
import PDFKit
import UIKit
import LiftCore
@testable import Lift

/// Review focus 5: a recipe longer than a page runs onto the next with no line
/// lost. Lays the text out with the same formatter Print hands the system, on
/// US Letter, and reads the pages back as text.
@MainActor
final class TextPrintingTests: XCTestCase {

    private func pages(for text: String) -> [String] {
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(TextPrinting.formatter(for: text), startingAtPageAt: 0)
        let paper = CGRect(x: 0, y: 0, width: 612, height: 792)
        renderer.setValue(paper, forKey: "paperRect")
        renderer.setValue(paper.insetBy(dx: 18, dy: 18), forKey: "printableRect")

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for page in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()

        guard let document = PDFDocument(data: data as Data) else { return [] }
        return (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
    }

    func testALongRecipeRunsOntoMorePagesWithNoLineLost() {
        let ingredients = (1...90).map { "\($0) g ingredient-\(String(format: "%03d", $0))" }
        let steps = (1...20).map { "Step-\(String(format: "%03d", $0)) of the method." }
        let text = RecipeText.text(title: "A long recipe", servings: 4, ingredients: ingredients,
                                   steps: steps, perServing: nil)

        let pages = pages(for: text)
        XCTAssertGreaterThan(pages.count, 1, "over a hundred lines do not fit one page")

        let printed = pages.joined(separator: "\n")
        let tokens = ingredients.map { $0.split(separator: " ").last.map(String.init) ?? $0 }
            + steps.map { String($0.prefix(8)) }
        for token in tokens {
            XCTAssertEqual(printed.components(separatedBy: token).count - 1, 1, "\(token) printed once")
        }
        XCTAssertTrue(pages[0].contains("A long recipe"))
        XCTAssertTrue(pages.last?.contains("Step-020") ?? false, "the last line is on the last page")
    }

    func testAShortTextIsOnePage() {
        let text = RecipeText.text(title: "Toast", servings: 1, ingredients: ["1 slice bread"],
                                   steps: ["Toast it."], perServing: nil)
        let pages = pages(for: text)
        XCTAssertEqual(pages.count, 1)
        XCTAssertTrue(pages[0].contains("1 slice bread"))
    }
}
