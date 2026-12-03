import Foundation
import Combine
import LiftSync

/// The newest shopping list the phone pushed, kept in a file so the watch has
/// it after a relaunch and with the phone out of reach -- a list is read in
/// the aisle, where the phone may be in a pocket or a car.
///
/// Read-mostly: the watch shows the phone's list and ticks it. A tick flips
/// the line here at once and goes to the phone (`toggle` returns it); the
/// phone's next push is the truth, so a tick the phone refused comes back
/// unticked.
public final class ShoppingListStore: ObservableObject {

    public enum State: Equatable {
        /// The phone has never sent a list.
        case noList
        /// It has, and nothing is planned or added.
        case empty
        case list(ShoppingListSnapshot)
    }

    @Published public private(set) var snapshot: ShoppingListSnapshot?
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
        snapshot = (try? Data(contentsOf: fileURL)).flatMap { try? ShoppingListSnapshot(data: $0) }
    }

    /// Where the watch app keeps it.
    public static var defaultURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return folder.appendingPathComponent("shopping-list.json")
    }

    public var state: State {
        guard let snapshot else { return .noList }
        return snapshot.isEmpty ? .empty : .list(snapshot)
    }

    /// Keeps the newer of what it has and what arrived: a push delivered late
    /// never puts an older list back.
    public func receive(_ incoming: ShoppingListSnapshot) {
        if let snapshot, incoming.generatedAt < snapshot.generatedAt { return }
        snapshot = incoming
        save()
    }

    /// Flips a line here and returns the tick to send. A key not on the list
    /// changes nothing and sends nothing.
    @discardableResult
    public func toggle(_ key: String, now: Date) -> ShoppingTick? {
        guard let snapshot,
              let line = snapshot.sections.flatMap(\.lines).first(where: { $0.key == key }) else { return nil }
        let ticked = !line.ticked
        self.snapshot = snapshot.ticking(key, ticked)
        save()
        return ShoppingTick(key: key, ticked: ticked, at: now)
    }

    private func save() {
        guard let snapshot, let data = try? snapshot.data() else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
