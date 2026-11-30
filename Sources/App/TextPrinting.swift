import UIKit

/// Print for Cook's plain texts: a recipe, a dough.
///
/// The system's own print path with `UISimpleTextPrintFormatter`, so there is
/// no PDF code and no file: the formatter lays the text out and runs it onto
/// as many pages as it needs, and the print sheet's own Save as PDF covers the
/// rest. Like Share, it is not a send and records nothing.
@MainActor
enum TextPrinting {

    /// Opens the print sheet for `text`. `title` names the job in the print
    /// queue and the saved PDF.
    static func present(title: String, text: String) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = title
        controller.printInfo = info
        controller.printFormatter = formatter(for: text)
        controller.present(animated: true)
    }

    /// The text at a readable body size, inside the page's printable area with
    /// a half-inch margin of its own, so nothing is cut by a printer that
    /// prints to the paper's edge.
    static func formatter(for text: String) -> UISimpleTextPrintFormatter {
        let formatter = UISimpleTextPrintFormatter(text: text)
        formatter.font = .systemFont(ofSize: 12)
        formatter.color = .black
        formatter.perPageContentInsets = UIEdgeInsets(top: 36, left: 36, bottom: 36, right: 36)
        return formatter
    }
}
