import Foundation
import LiftSync

/// The phone's goals and day totals, as last received, in the App Group so the
/// app and its complications read the same ones.
///
/// An older phone sends neither key and changes nothing here. A phone that
/// sends the day feed always sends totals, so a context with totals and no
/// goals means the person turned their goal off: the stored goals are cleared.
public final class FaceInputStore {
    static let goalsKey = "com.dugcanlift.lift.faceGoals"
    static let totalsKey = "com.dugcanlift.lift.faceTotals"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = FaceSuite.defaults()) {
        self.defaults = defaults
    }

    public var goals: DayGoals? { read(DayGoals.self, key: Self.goalsKey) }
    public var totals: DayTotals? { read(DayTotals.self, key: Self.totalsKey) }

    /// Takes whatever of the day feed `context` carries; true if anything changed.
    @discardableResult
    public func receive(context: [String: Any]) -> Bool {
        guard DayFeedContext.isDayFeedPhone(context) else { return false }
        var changed = false
        if let totals = DayFeedContext.totals(in: context), totals != self.totals {
            write(totals, key: Self.totalsKey)
            changed = true
        }
        let incoming = DayFeedContext.goals(in: context)
        if incoming != goals {
            if let incoming { write(incoming, key: Self.goalsKey) } else { defaults.removeObject(forKey: Self.goalsKey) }
            changed = true
        }
        return changed
    }

    private func read<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? SyncEnvelope.decoder.decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T, key: String) {
        if let data = try? SyncEnvelope.encoder.encode(value) { defaults.set(data, forKey: key) }
    }
}
