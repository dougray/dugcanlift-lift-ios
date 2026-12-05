import Foundation

/// The phone's shopping list as the watch shows it, defined by
/// `Watch/contracts/shopping-list.schema.json` and carried by
/// `SHOPPING_LIST_PUSHED`.
///
/// The phone is the only place the list is built. It sends every line its
/// own Shopping screen shows -- the plan's and the ones the person added --
/// already grouped by aisle in the kit's order and already worded, so the
/// watch carries no aisle table, no parser and no amount formatter. The watch
/// shows it and ticks; it never adds, renames or removes a line.
public struct ShoppingListSnapshot: Codable, Equatable, Sendable {

    public struct Line: Codable, Equatable, Sendable {
        /// The line's tick key exactly as the phone stores it: the plan
        /// line's key, or `added:<lowercase id>` for one the person added.
        public var key: String
        public var name: String
        /// The text the phone's row shows under the name (amounts, then any
        /// unparsed text); empty when it shows nothing.
        public var amounts: String
        /// The line's note. Absent, never empty or `null`, when it has none.
        public var note: String?
        public var ticked: Bool

        public init(key: String, name: String, amounts: String, note: String? = nil, ticked: Bool) {
            self.key = key
            self.name = name
            self.amounts = amounts
            self.note = note
            self.ticked = ticked
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(key, forKey: .key)
            try container.encode(name, forKey: .name)
            try container.encode(amounts, forKey: .amounts)
            try container.encodeIfPresent(note, forKey: .note)
            try container.encode(ticked, forKey: .ticked)
        }
    }

    public struct Section: Codable, Equatable, Sendable {
        /// The aisle's id: produce, meat, dairy, bakery, frozen, canned,
        /// pantry, spices, drinks or other.
        public var aisle: String
        /// The aisle's heading as the phone shows it ("Meat & seafood").
        public var heading: String
        public var lines: [Line]

        public init(aisle: String, heading: String, lines: [Line]) {
            self.aisle = aisle
            self.heading = heading
            self.lines = lines
        }
    }

    /// When the phone built it. A watch keeps the newer of two.
    public var generatedAt: Date
    /// In aisle order, empty aisles left out.
    public var sections: [Section]

    /// So a list always fits one message, whatever the phone's screen holds.
    public static let maxLines = 200
    public static let maxStringBytes = 80

    public init(generatedAt: Date, sections: [Section]) {
        self.generatedAt = generatedAt
        self.sections = sections
    }

    /// Nothing planned and nothing added.
    public var isEmpty: Bool { sections.allSatisfy { $0.lines.isEmpty } }

    /// At most `maxLines` lines, in order, and every string at most
    /// `maxStringBytes` UTF-8 bytes, cut on a character boundary. A section
    /// left with no line is dropped.
    public func capped() -> ShoppingListSnapshot {
        var remaining = Self.maxLines
        var out: [Section] = []
        for section in sections where remaining > 0 {
            let lines = section.lines.prefix(remaining).map { line in
                Line(key: Self.cut(line.key), name: Self.cut(line.name), amounts: Self.cut(line.amounts),
                     note: line.note.map(Self.cut), ticked: line.ticked)
            }
            remaining -= lines.count
            if !lines.isEmpty {
                out.append(Section(aisle: Self.cut(section.aisle), heading: Self.cut(section.heading),
                                   lines: Array(lines)))
            }
        }
        return ShoppingListSnapshot(generatedAt: generatedAt, sections: out)
    }

    /// The longest prefix of whole characters that fits the byte cap.
    static func cut(_ text: String) -> String {
        guard text.utf8.count > maxStringBytes else { return text }
        var out = ""
        var bytes = 0
        for character in text {
            let size = String(character).utf8.count
            guard bytes + size <= maxStringBytes else { break }
            out.append(character)
            bytes += size
        }
        return out
    }

    /// The same list with every line's tick as `ticked` says, for the watch's
    /// own optimistic tick before the phone's next push confirms it.
    public func ticking(_ key: String, _ ticked: Bool) -> ShoppingListSnapshot {
        var copy = self
        for s in copy.sections.indices {
            for l in copy.sections[s].lines.indices where copy.sections[s].lines[l].key == key {
                copy.sections[s].lines[l].ticked = ticked
            }
        }
        return copy
    }
}

/// `SHOPPING_TICK`'s payload, watch to phone: the person ticked or unticked a
/// line at `at`. The phone applies it only when it is newer than the phone's
/// own last change to that key, then pushes the list again.
public struct ShoppingTick: Codable, Equatable, Sendable {
    public var key: String
    public var ticked: Bool
    public var at: Date

    public init(key: String, ticked: Bool, at: Date) {
        self.key = key
        self.ticked = ticked
        self.at = at
    }
}

extension ShoppingListSnapshot {
    /// The bytes the watch keeps on disk, in the envelope's own encoding.
    public func data() throws -> Data { try SyncEnvelope.encoder.encode(self) }

    public init(data: Data) throws {
        self = try SyncEnvelope.decoder.decode(ShoppingListSnapshot.self, from: data)
    }
}

/// The words the watch's Shopping screen says, shared with Wear OS.
public enum ShoppingWatchWords {
    public static let title = String(localized: "Shopping")
    public static let noList = String(localized: "Open LIFT on your phone to load the list.")
    /// The phone's own words for an empty list.
    public static let empty = String(localized: "Nothing planned for the next week, so there is nothing to buy yet.")
}
