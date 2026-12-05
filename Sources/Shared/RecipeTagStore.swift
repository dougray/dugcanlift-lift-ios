import Foundation
import LiftCore

/// A recipe's tags, kept beside the recipe rather than on it.
///
/// `Recipe` is LiftKit's shared `@Model`, so a `tags` property there would be a
/// schema change for LIFT iPhone and Coach iPhone both. Tags are a side-car in
/// `UserDefaults` instead, as `RoadPicks` and `PlanMeals` are: JSON
/// `{uuidString: [tag]}` under `recipeTags`, and no key at all when no recipe
/// has a tag, never `{}`. The rules (trimmed, blank dropped, one tag per
/// spelling ignoring case, first-typed case kept) are the kit's `RecipeTags`,
/// shared by all six Cook builds.
///
/// Tags never reach a number: not a plan link, a total, a shopping line or an
/// amount. A deleted recipe's tags go with it (`remove`).
struct RecipeTagStore {
    static let storageKey = "recipeTags"
    /// The editor's field stops accepting text here (the kit's number). The
    /// rule itself never cuts, so a longer tag arriving in a backup is kept
    /// whole.
    static let maxTypedLength = RecipeTags.editorMaxLength

    let defaults: UserDefaults

    /// No default on purpose: a test that took `.standard` would write into
    /// the installed app.
    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func tags(for id: UUID) -> [String] {
        Self.decode(defaults.data(forKey: Self.storageKey))[id] ?? []
    }

    /// Normalized on the way in; an empty list removes the recipe's entry.
    func set(_ tags: [String], for id: UUID) {
        var map = all()
        let clean = RecipeTags.normalize(tags)
        if clean.isEmpty { map[id] = nil } else { map[id] = clean }
        write(map)
    }

    func remove(_ id: UUID) {
        var map = all()
        guard map.removeValue(forKey: id) != nil else { return }
        write(map)
    }

    func all() -> [UUID: [String]] {
        Self.decode(defaults.data(forKey: Self.storageKey))
    }

    /// Junk reads as no tags: an entry whose key is not a UUID, or whose value
    /// is not a list of strings, is skipped, never fatal.
    static func decode(_ data: Data?) -> [UUID: [String]] {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        var out: [UUID: [String]] = [:]
        for (key, value) in object {
            guard let id = UUID(uuidString: key) else { continue }
            let tags = RecipeTags.lenient(value)
            if !tags.isEmpty { out[id] = tags }
        }
        return out
    }

    private func write(_ map: [UUID: [String]]) {
        guard !map.isEmpty else {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        let object = Dictionary(uniqueKeysWithValues: map.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

/// The words tags say, shared by all six Cook builds.
enum TagWords {
    static let tags = String(localized: "Tags")
    static let addTag = String(localized: "Add tag")
    static let all = String(localized: "All")
}
