import Foundation
import LiftCore

/// "Show effort as RIR" (Settings → Training; LIFT superproject spec
/// `2026-12-02-train-from-alpha-progression-design.md`, item 27).
///
/// RIR is reps in reserve, 10 − RPE. **Only the words change**: a set, a
/// routine, the backup, the CSV, Send to Coach and a plan link all keep RPE,
/// so flipping the setting changes nothing stored and a coach reads the same.
/// Every place this app prints effort goes through LiftCore's `Effort`.
///
/// Stored as `effortScale` = "rir" only while on, as LIFT web stores
/// `lift.effortScale`. A preference about this device, not in the backup.
enum EffortSetting {
    static let key = "effortScale"

    static func scale(_ raw: String?) -> EffortScale { raw == EffortScale.rir.rawValue ? .rir : .rpe }

    static func current(_ defaults: UserDefaults = .standard) -> EffortScale {
        scale(defaults.string(forKey: key))
    }

    static func set(_ scale: EffortScale, in defaults: UserDefaults = .standard) {
        if scale == .rir { defaults.set(scale.rawValue, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// What an effort field shows for a stored RPE: the RPE, or 10 − RPE.
    static func fieldValue(rpe: Double?, scale: EffortScale) -> Double? {
        rpe.flatMap { Double(Effort.text(rpe: $0, scale: scale)) }
    }

    /// The RPE to store from an effort field. Blank is no effort. Under RPE a
    /// 0 is blank too, as the field has always read it; under RIR a 0 is
    /// "nothing left", RPE 10. Outside 0...10 is refused, so the field keeps
    /// nothing rather than an invented number.
    static func rpe(fromField value: Double?, scale: EffortScale) -> Double? {
        guard let value else { return nil }
        if scale == .rpe, value == 0 { return nil }
        return Effort.rpe(typed: value, scale: scale)
    }
}
