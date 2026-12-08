import SwiftUI
import SwiftData
import HealthKit
import LiftCore
import LiftMap
import LiftMapCore

struct SettingsView: View {
    @Environment(\.modelContext) private var context

    @AppStorage("weightUnit") private var unitRaw = WeightUnit.pounds.rawValue
    @AppStorage("distanceUnit") private var distanceUnitRaw = DistanceUnit.miles.rawValue
    @AppStorage("servingUnit") private var servingUnitRaw = ServingUnit.grams.rawValue
    @AppStorage(WatchPlanSettings.restSecondsKey) private var watchRestSeconds =
        WatchPlanSettings.defaultRestSeconds
    @AppStorage(LiveSessionScreen.enabledKey) private var keepsScreenOn =
        LiveSessionScreen.defaultEnabled
    @AppStorage(ProgressionRule.enabledKey) private var suggestsNextWeight = true
    @AppStorage(LighterWeek.enabledKey) private var suggestsLighterWeek = true
    @AppStorage(WarmupSuggestion.enabledKey) private var suggestsWarmups = true
    @AppStorage(EffortSetting.key) private var effortRaw = EffortScale.rpe.rawValue

    @Query(filter: #Predicate<WorkoutDay> { $0.healthKitUUID == nil })
    private var unsynced: [WorkoutDay]

    @State private var health = HealthKitManager.shared
    @State private var isRequesting = false
    @State private var latestWeight: String?
    /// Where the newest recorded run began, for the Maps section to offer.
    @State private var lastRunStart: (Double, Double)?
    @State private var oneFix = OneLocationFix()

    private var unit: WeightUnit {
        WeightUnit(rawValue: unitRaw) ?? .kilograms
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    AppearancePicker()
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("System follows this device's light or dark setting.")
                }

                Section("Units") {
                    Picker("Weight", selection: $unitRaw) {
                        ForEach(WeightUnit.allCases, id: \.rawValue) { unit in
                            Text(unit.abbreviation).tag(unit.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Weights are always stored in kilograms; this only changes how they're shown.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("Distance", selection: $distanceUnitRaw) {
                        ForEach(DistanceUnit.allCases, id: \.rawValue) { unit in
                            Text(unit.abbreviation).tag(unit.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Distances are always stored in meters; this only changes how they're shown.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("Serving size", selection: $servingUnitRaw) {
                        ForEach(ServingUnit.allCases, id: \.rawValue) { unit in
                            Text(unit.abbreviation).tag(unit.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Serving amounts are always stored in grams; this only changes how they're shown.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // The watch shows weights and distances in these units too;
                // it hears about a change on the next context push.
                .onChange(of: unitRaw) { WatchSyncReceiver.shared?.pushRecentFoodsSnapshot() }
                .onChange(of: distanceUnitRaw) { WatchSyncReceiver.shared?.pushRecentFoodsSnapshot() }

                // Street maps are drawn from areas the person downloads here;
                // nothing downloads or updates on its own. No store (the file
                // could not be opened) means no section rather than a broken one.
                if let streets = StreetStore.shared {
                    MapsSection(store: streets,
                                location: { await oneFix.current() },
                                lastRunStart: lastRunStart)
                }

                HeartRateSettingsSection()

                Section {
                    Stepper(value: $watchRestSeconds,
                            in: WatchPlanSettings.restSecondsRange,
                            step: WatchPlanSettings.restSecondsStep) {
                        LabeledContent("Rest between sets",
                                       value: SetMetrics.clock(watchRestSeconds))
                    }
                    Toggle("Keep the screen on", isOn: $keepsScreenOn)
                    Toggle("Suggest the next weight", isOn: $suggestsNextWeight)
                    Toggle("Suggest a lighter week", isOn: $suggestsLighterWeek)
                    Toggle("Suggest warmups", isOn: $suggestsWarmups)
                    NavigationLink("Gyms") {
                        GymsView()
                    }
                } header: {
                    Text("Training")
                } footer: {
                    Text("In a live session, tick a set done to start your rest. If you allow notifications, LIFT tells you when it's over, even with your phone locked. Your Apple Watch rests for the same time. While a live session is running, the screen doesn't lock. A gym's plates and bars work out what to load for a set on a bar, and its equipment narrows exercise search to what you have. For an exercise from one of your own routines, LIFT suggests the next weight from your last session: up a step when every set reached its reps, the same again when one didn't, and a little lighter after two short sessions in a row. LIFT works out warmups from your working weight and the plates you have, and adds them when you tap Add.")
                }

                Section {
                    Toggle("Show effort as RIR", isOn: Binding(
                        get: { EffortSetting.scale(effortRaw) == .rir },
                        set: { on in
                            effortRaw = on ? EffortScale.rir.rawValue : EffortScale.rpe.rawValue
                            // The watch's stepper follows the phone.
                            WatchSyncReceiver.shared?.pushTodaysPlan()
                        }))
                } footer: {
                    Text("RIR is reps in reserve: how many more you could have done. LIFT shows it as 10 − RPE and still saves RPE, so your log and your coach read the same.")
                }

                CoachSection()

                BackupSection()

                Section("Apple Health") {
                    let layout = HealthSettingsLayout.of(
                        isAvailable: health.isAvailable,
                        isWorkoutWritingAuthorized: health.isWorkoutWritingAuthorized,
                        status: health.requestStatus)
                    if layout == .unavailable {
                        Text("Not available on this device")
                            .foregroundStyle(.secondary)
                    } else if layout.showsConnected {
                        Label("Connected", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)

                        LabeledContent("Waiting to sync", value: "\(unsynced.count)")

                        Button("Sync now", systemImage: "arrow.triangle.2.circlepath") {
                            Task { await health.syncPending(context: context) }
                        }
                        .disabled(unsynced.isEmpty)

                        if let latestWeight {
                            LabeledContent("Latest weight", value: latestWeight)
                        }

                        if layout.showsConnectButton {
                            // Connected before heart rate and VO2 max were
                            // read: HealthKit still has those to ask, and
                            // nothing else will.
                            connectButton
                        }
                    } else if layout == .openSettings {
                        // Already asked, and HealthKit will not show the sheet
                        // again: a "Connect" button here would do nothing.
                        Button("Open Settings", systemImage: "gear") {
                            HealthSettingsLink.open()
                        }
                        Text("Lift has asked already, so iOS won't ask again. To let Lift write your workouts, runs, walks and hikes and read your weight, steps, heart rate and VO2 max, turn them on in Settings › Privacy & Security › Health › LIFT.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        connectButton
                    }

                    if let error = health.lastSyncError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("Data sources") {
                    attribution(
                        String(localized: "Exercises"),
                        detail: String(localized: "free-exercise-db (public domain) and wger (CC BY-SA 3.0)")
                    )
                    attribution(
                        String(localized: "Food"),
                        detail: String(localized: "USDA FoodData Central (public domain) and Open Food Facts (ODbL)")
                    )
                    attribution(
                        String(localized: "Barcodes"),
                        detail: BrandedFoodWords.citation
                    )
                    Text("These databases are distributed separately under their own licenses.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    attribution(
                        String(localized: "Street maps"),
                        detail: String(localized: "© OpenStreetMap contributors (ODbL), vector tiles from OpenFreeMap. Drawn with MapLibre Native (BSD 2-Clause). Street names in Noto Sans (SIL Open Font License 1.1).")
                    )
                    NavigationLink("Map licenses") {
                        MapLicenseView()
                    }
                }
            }
            .readableListMargins()
            .navigationTitle("Settings")
            .task {
                lastRunStart = newestRunStart()
                await health.refreshAuthorizationState()
                await loadWeight()
            }
        }
    }

    /// The first recorded point of the newest run, if it recorded any. One
    /// row is fetched, not every run with its route.
    private func newestRunStart() -> (Double, Double)? {
        var newest = FetchDescriptor<OutdoorActivity>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        newest.fetchLimit = 1
        guard let first = (try? context.fetch(newest))?.first?.routePoints.first else { return nil }
        return (first.latitude, first.longitude)
    }

    private func attribution(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var connectButton: some View {
        Button("Connect Apple Health", systemImage: "heart.fill") {
            authorize()
        }
        .disabled(isRequesting)
        Text("Lift writes your workouts, runs, walks and hikes to Health, and reads your weight, steps, heart rate and VO2 max.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func authorize() {
        isRequesting = true
        Task {
            defer { isRequesting = false }
            do {
                if try await health.authorize(.userAction) == .openSettings {
                    HealthSettingsLink.open()
                    return
                }
                await health.syncPending(context: context)
                await loadWeight()
            } catch {
                health.lastSyncError = error.localizedDescription
            }
        }
    }

    private func loadWeight() async {
        guard health.isAvailable else { return }
        if let latest = try? await health.latestBodyMassKg() {
            let value = unit.fromKilograms(latest.kilograms)
            latestWeight = String(format: "%.1f %@", value, unit.abbreviation)
        }
    }
}
