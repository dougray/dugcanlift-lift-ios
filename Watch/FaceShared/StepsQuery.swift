import HealthKit
import LiftFace

/// Today's steps from HealthKit, for the watch app and the steps complication.
/// Every rule about what the answer means is `StepsResolver`'s; this only asks.
enum StepsQuery {
    private static var stepType: HKQuantityType { HKQuantityType(.stepCount) }

    /// A DEBUG stand-in so a simulator with no step data can show the count path:
    /// the app copies `LIFT_FACE_STEPS` (a launch variable) into the App Group, and
    /// both targets read it here. Release builds have none of this.
    static let debugOverrideKey = "com.dugcanlift.lift.debugFaceSteps"

    static func read(store: HKHealthStore, now: Date, calendar: Calendar) async -> StepsReading {
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["LIFT_FACE_STEPS"], let value = Double(text) {
            FaceSuite.defaults().set(value, forKey: debugOverrideKey)
        }
        if let value = FaceSuite.defaults().object(forKey: debugOverrideKey) as? Double {
            return StepsReading(request: .asked, sum: value, failed: false)
        }
        #endif
        guard HKHealthStore.isHealthDataAvailable() else {
            return StepsReading(request: .unknown, sum: nil, failed: true)
        }
        let request: StepsReading.Request
        switch try? await store.statusForAuthorizationRequest(toShare: [], read: [stepType]) {
        case .shouldRequest: request = .shouldRequest
        case .unnecessary: request = .asked
        default: request = .unknown
        }
        // Never ask here: only the app's own button does, and the extension never.
        if request == .shouldRequest { return StepsReading(request: .shouldRequest, sum: nil, failed: false) }

        let predicate = HKQuery.predicateForSamples(withStart: calendar.startOfDay(for: now), end: now)
        do {
            let sum: Double? = try await withCheckedThrowingContinuation { continuation in
                let query = HKStatisticsQuery(quantityType: stepType, quantitySamplePredicate: predicate,
                                              options: .cumulativeSum) { _, statistics, error in
                    if let error {
                        // "No data" is an answer (nothing recorded), not a failure.
                        if (error as? HKError)?.code == .errorNoData {
                            continuation.resume(returning: nil)
                        } else {
                            continuation.resume(throwing: error)
                        }
                    } else {
                        continuation.resume(returning: statistics?.sumQuantity()?.doubleValue(for: .count()))
                    }
                }
                store.execute(query)
            }
            return StepsReading(request: request, sum: sum, failed: false)
        } catch {
            return StepsReading(request: request, sum: nil, failed: true)
        }
    }

    /// The Health sheet for step counts. Called only from the watch app's own
    /// "Steps: allow in LIFT" button, never from the extension.
    static func requestAccess(store: HKHealthStore) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try? await store.requestAuthorization(toShare: [], read: [stepType])
    }
}
