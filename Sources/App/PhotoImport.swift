import Foundation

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

    static let row = String(localized: "Import from a photo")
    static let reading = String(localized: "Reading the photo…")
    static let nothingRead = String(localized: "Couldn't read any text in that photo. Try a clearer or closer one.")
    static let checkNumbers = String(localized: "Check the numbers. A photo can misread them.")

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

