import UIKit

/// The one owner of `UIApplication.isIdleTimerDisabled`.
///
/// Two things hold the screen on: a live session (`LiveSessionScreen`) and
/// Cook mode. Each says whether it wants the screen, and the screen stays on
/// while either does. Two writers of the flag itself would let one release
/// the other's hold: closing Cook mode between sets would let a live
/// session's phone sleep on the bench. Never write `isIdleTimerDisabled`
/// anywhere else.
@MainActor
final class ScreenHold {
    enum Reason: Hashable {
        case liveSession, cookMode
    }

    static let shared = ScreenHold { UIApplication.shared.isIdleTimerDisabled = $0 }

    private var reasons: Set<Reason> = []
    private let apply: (Bool) -> Void

    /// `apply` receives the answer each time it may have changed. Tests pass
    /// their own; the app's is the idle timer.
    init(apply: @escaping (Bool) -> Void) {
        self.apply = apply
    }

    var isHolding: Bool { !reasons.isEmpty }

    func set(_ reason: Reason, holding: Bool) {
        if holding { reasons.insert(reason) } else { reasons.remove(reason) }
        apply(isHolding)
    }
}
