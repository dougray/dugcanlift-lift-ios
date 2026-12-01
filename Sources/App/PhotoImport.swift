import Foundation
import ImageIO

/// "Import from a photo", as a value with no view in it: what the caption
/// editor's box and the line under it say while pictures are read.
///
/// The pictures themselves are never here. They are read on the device by
/// Apple's Vision (LiftKit's `LiftPhotoText`), held only while they are read,
/// and never stored, backed up or sent. What comes back goes into the box the
/// person already pastes into, replacing it as a paste does; nothing is saved
/// from a photo, and `IngredientParser` still reads every number from the
/// text the person finally approves.
struct PhotoImport: Equatable {
    enum Phase: Equatable {
        case idle
        case reading
        case done(String)
        case nothingRead
    }

    static let row = "Import from a photo"
    static let reading = "Reading the photo…"
    static let nothingRead = "Couldn't read any text in that photo. Try a clearer or closer one."
    static let checkNumbers = "Check the numbers. A photo can misread them."

    private(set) var phase: Phase = .idle

    /// The picker closed with `count` pictures. None is a cancel, and changes
    /// nothing.
    mutating func picked(count: Int) {
        guard count > 0, canPick else { return }
        phase = .reading
    }

    /// The joined text of every picture. Empty only when every picture came
    /// back empty: one blank picture beside a caption is not a failure.
    mutating func finished(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        phase = trimmed.isEmpty ? .nothingRead : .done(text)
    }

    mutating func cancelled() {
        if phase == .reading { phase = .idle }
    }

    /// Text for the box, once; nil leaves the box as it was.
    var boxText: String? {
        if case .done(let text) = phase { return text }
        return nil
    }

    /// The line under the box.
    var note: String? {
        switch phase {
        case .idle: return nil
        case .reading: return Self.reading
        case .done: return Self.checkNumbers
        case .nothingRead: return Self.nothingRead
        }
    }

    /// No second pick while a read runs.
    var canPick: Bool { phase != .reading }
    var isReading: Bool { phase == .reading }
}

extension PhotoImport {
    /// A picked picture's bytes as an image and its EXIF orientation, so a
    /// sideways camera photo reads upright. The bytes are dropped by the
    /// caller as soon as the read returns.
    static func image(from data: Data) -> (CGImage, CGImagePropertyOrientation)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let raw = (properties?[kCGImagePropertyOrientation] as? UInt32) ?? 1
        return (image, CGImagePropertyOrientation(rawValue: raw) ?? .up)
    }
}
