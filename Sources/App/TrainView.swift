import SwiftUI
import SwiftData
import WidgetKit
import LiftCore
import LiftReference
import LiftSync
import LiftMap

/// Day-based training log. Previous / Next walks calendar days; a day record
/// is created lazily on first edit so browsing empty dates costs nothing.
struct TrainView: View {
    @Environment(\.modelContext) private var context
    @AppStorage("weightUnit") private var unitRaw = WeightUnit.pounds.rawValue

    @AppStorage(PerSideLogging.storageKey) private var perSideRaw = "{}"

    @State private var selectedDate = Date.now
    @State private var showingPicker = false
    @Environment(\.pageWidth) private var pageWidth

    /// The week the "what you were asked to do" card is showing, and the day of
    /// it it has open. Both nil means "follow Train": the week containing the
    /// day on screen, with that day open. The card's own arrows set the first,
    /// a row sets the second, and Previous / Next clears both -- moving a day
    /// should not leave the card describing a week the rest of the screen has
    /// left.
    @State private var planWeekAnchor: String?
    @State private var planWeekOpen: String?

    private var unit: WeightUnit { WeightUnit(rawValue: unitRaw) ?? .pounds }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                    dayNavigator

                    // The day's lifting on the left and its runs, walks and
                    // hikes on the right, once each half is wide enough for a
                    // set's inline editor (weight x reps @ RPE, Warmup).
                    AdaptiveColumns(columns: AdaptiveLayout.columns(
                        for: AdaptiveLayout.contentWidth(forPage: pageWidth), minWidth: 394)) {
                        VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                            // "Gym: Home", only with two or more gyms.
                            GymMenu()

                            LighterWeekCard(date: selectedDate, unit: unit)

                            Text("Focus")
                                .font(Theme.sectionLabel)
                                .foregroundStyle(Theme.textPrimary)

                            FocusPicker(date: selectedDate)

                            ScheduledSessionBanner(date: selectedDate)

                            UpNextBanner(date: selectedDate)

                            // The coach's week, under the coach's own card for
                            // the day and above the day's own log -- the day's
                            // action first, the week as the context under it,
                            // where LIFT web puts it. Absent entirely when the
                            // week on screen books no training.
                            PlanWeekCard(date: selectedDate,
                                         anchor: $planWeekAnchor,
                                         open: $planWeekOpen) { key in
                                guard let date = DayKey.date(from: key) else { return }
                                selectedDate = date
                            }

                            DayEditor(date: selectedDate, unit: unit, showingPicker: $showingPicker)

                            NewBestsCard(date: selectedDate, unit: unit)
                        }

                        VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                            OutdoorDaySection(date: selectedDate)

                            OutdoorHighlights()

                            MusclesThisWeekCard()

                            TrainingYearCard()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
                .adaptivePageWidth()
            }
            .liftScreen()
            .safeAreaInset(edge: .bottom) { RestBanner() }
            // Number pads have no return key: Done above the keyboard, and a
            // drag on the page puts it away.
            .keyboardDoneButton()
            // The NavigationStack paints the system background (white/black)
            // over RootView's Theme.background, which Home, Food and Cook
            // show because they sit in no stack. Paint it back, edge to edge.
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingPicker) {
                ExercisePickerView { record in
                    addExercise(record)
                }
            }
        }
    }

    // MARK: Day navigation

    private var dayNavigator: some View {
        HStack {
            Button("Previous") { shift(-1) }
                .foregroundStyle(Theme.accentText)
            Spacer()
            Text(relativeLabel)
                .scaledFont(size: 22, weight: .heavy)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Button("Next") { shift(1) }
                .foregroundStyle(isToday ? Theme.textSecondary : Theme.accentText)
                .disabled(isToday)
        }
        .scaledFont(size: 16, weight: .semibold)
        .padding(.top, 8)
    }

    private var isToday: Bool {
        DayKey.make(from: selectedDate) == DayKey.today
    }

    private var relativeLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(selectedDate) { return String(localized: "Today") }
        if calendar.isDateInYesterday(selectedDate) { return String(localized: "Yesterday") }
        return selectedDate.formatted(.dateTime.weekday(.abbreviated).month().day())
    }

    private func shift(_ days: Int) {
        guard let moved = Calendar.current.date(byAdding: .day, value: days, to: selectedDate)
        else { return }
        selectedDate = moved
        // Moving a day should not leave the week card describing a week the
        // rest of the screen has left.
        planWeekAnchor = nil
        planWeekOpen = nil
    }

    private func addExercise(_ record: ExerciseRecord) {
        let day = WorkoutQueries.fetchOrCreate(selectedDate, in: context)
        let entry = ExerciseEntry(
            exerciseRefID: record.id,
            name: record.name,
            orderIndex: day.exercises.count,
            primaryMuscle: record.primaryMuscle,
            equipment: record.equipment
        )
        // The preference is answered before the exercise exists, so the set
        // that comes with it can already carry a side. Without this, the very
        // first set of every single-arm lift would be a two-sided one the
        // lifter has to go back and fix.
        let perSide = PerSideLogging.effective(
            name: record.name, equipment: record.equipment, in: perSideRaw)
        entry.sets = [SetEntry(orderIndex: 0, side: perSide ? .left : nil)]
        day.exercises.append(entry)
        try? context.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Bodybuilding / powerlifting / crossfit / conditioning, for one day.
///
/// Backed by `@Query` rather than an ad-hoc `context.fetch` in a computed
/// property, so the highlighted chip actually updates when tapped — SwiftData
/// only re-renders views that hold a live query on the changed object.
private struct FocusPicker: View {
    @Environment(\.modelContext) private var context
    let date: Date

    @Query private var days: [WorkoutDay]

    init(date: Date) {
        self.date = date
        let key = DayKey.make(from: date)
        _days = Query(filter: #Predicate<WorkoutDay> { $0.dayKey == key })
    }

    private var currentFocus: TrainingFocus { days.first?.focus ?? .bodybuilding }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(TrainingFocus.allCases) { focus in
                    LiftChip(label: focus.displayName, isSelected: currentFocus == focus) {
                        setFocus(focus)
                    }
                }
            }
        }
    }

    private func setFocus(_ focus: TrainingFocus) {
        let day = days.first ?? WorkoutQueries.fetchOrCreate(date, in: context)
        day.focus = focus
        try? context.save()
    }
}

/// "Coach scheduled: Lower A" for the selected day, if a coach's plan
/// scheduled anything here. Tapping it starts the routine the same manual
/// way starting any routine already works — this never pre-creates a
/// WorkoutDay on its own.
private struct ScheduledSessionBanner: View {
    let date: Date
    @Environment(\.modelContext) private var context

    @Query private var sessions: [ScheduledSession]

    init(date: Date) {
        self.date = date
        let key = DayKey.make(from: date)
        _sessions = Query(filter: #Predicate<ScheduledSession> { $0.dayKey == key })
    }

    var body: some View {
        ForEach(sessions) { session in
            Button {
                start(session)
            } label: {
                Label("Coach scheduled: \(session.routineName)", systemImage: "person.crop.circle.badge.clock")
            }
        }
    }

    private func start(_ session: ScheduledSession) {
        // Bind to a local constant before the #Predicate closure rather than
        // reading the property inside it — matches the pattern
        // PlanImporter.accept already uses elsewhere in this codebase.
        let targetRoutineID = session.routineID
        let descriptor = FetchDescriptor<Routine>(
            predicate: #Predicate<Routine> { $0.id == targetRoutineID }
        )
        guard let routine = try? context.fetch(descriptor).first else { return }
        routine.startSession(on: date, in: context)
    }
}

/// "Up next: Pull · Push/Pull/Legs", on today's page while nothing has been
/// logged on it and no coach has booked it: the next routine of the rotation
/// most recently trained (`RoutineRotation`). A suggestion, started by a tap
/// the way any routine is. Only today, because a rotation's next step is
/// about now: on a day gone by it would be a guess about what came after.
private struct UpNextBanner: View {
    let date: Date
    @Environment(\.modelContext) private var context

    @Query private var routines: [Routine]
    @Query(RoutineRotation.recentDays) private var recentDays: [WorkoutDay]
    @Query private var scheduled: [ScheduledSession]

    init(date: Date) {
        self.date = date
        let key = DayKey.make(from: date)
        _scheduled = Query(filter: #Predicate<ScheduledSession> { $0.dayKey == key })
    }

    private var suggestion: (routine: Routine, folder: String)? {
        guard Calendar.current.isDateInToday(date), scheduled.isEmpty else { return nil }
        let key = DayKey.make(from: date)
        if let today = recentDays.first(where: { DayKey.make(from: $0.date) == key }),
           !today.exercises.isEmpty { return nil }
        guard let current = RoutineRotation.current(RoutineRotation.folders(routines),
                                                    days: recentDays.map(RoutineRotation.day)),
              let routine = routines.first(where: { $0.id == current.upNext.routineID })
        else { return nil }
        return (routine, current.folder)
    }

    var body: some View {
        if let suggestion {
            Button {
                suggestion.routine.startSession(on: date, in: context)
            } label: {
                Label("Up next: \(suggestion.routine.name) · \(suggestion.folder)",
                      systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }
}

/// The card containing name, summary and every exercise for one day.
private struct DayEditor: View {
    @Environment(\.modelContext) private var context
    let date: Date
    let unit: WeightUnit
    @Binding var showingPicker: Bool

    @Query private var days: [WorkoutDay]
    /// Supersets, drop sets and rest-pause on the day's logged rows, copied
    /// there when a routine was started (`RoutineSetTypes`).
    @AppStorage(RoutineSetTypes.storageKey) private var setTypesData = Data()
    /// What an Apple Watch measured during a session it ran: each set's
    /// figure and each session's pair (`WorkoutHeartRates`). Empty for a
    /// session logged here, which reads no heart rate.
    @ObservedObject private var heartRates = WorkoutHeartRateStore.shared

    init(date: Date, unit: WeightUnit, showingPicker: Binding<Bool>) {
        self.date = date
        self.unit = unit
        self._showingPicker = showingPicker
        let key = DayKey.make(from: date)
        _days = Query(filter: #Predicate<WorkoutDay> { $0.dayKey == key })
    }

    private var day: WorkoutDay? { days.first }

    var body: some View {
        LiftCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Workout name")
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)

                TextField("Push, Pull, Legs…", text: nameBinding)
                    .scaledFont(size: 18)
                    .foregroundStyle(Theme.textPrimary)
                    .textFieldStyle(.plain)

                if let day, day.totalSetCount > 0 {
                    Text(day.summary(unit: unit))
                        .font(Theme.detail)
                        .foregroundStyle(Theme.textSecondary)
                }

                // "Heart rate: average 118 · max 156 bpm", one line per watch
                // session filed under this day, and nothing at all for a day
                // with none. Shown, never graded: no zone, no colour.
                if let day {
                    ForEach(heartRates.rates.sessions(on: day.id), id: \.sessionID) { session in
                        if let line = HeartRateWords.session(averageBpm: session.averageBpm,
                                                             maxBpm: session.maxBpm) {
                            Text(line)
                                .font(Theme.detail)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }

                if let day {
                    let exercises = day.orderedExercises
                    let labels = RoutineSetTypes.decode(setTypesData).loggedLabels(exercises)
                    ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                        ExerciseBlock(exercise: exercise, unit: unit,
                                      focus: day.focus, isLive: day.isLive,
                                      groupLabel: labels[index],
                                      heartRates: heartRates.rates) { set in
                            ticked(set, of: exercise, in: day)
                        }
                        Divider().overlay(Theme.hairline)
                    }
                }

                Button {
                    showingPicker = true
                } label: {
                    Label("Add exercise", systemImage: "plus")
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.accentText)
                }

                liveSessionControl
            }
        }
    }

    /// A set ticked done: the rest it starts, read off the whole day, because
    /// inside a superset the next set is another exercise's (`SessionRest`).
    private func ticked(_ set: SetEntry, of exercise: ExerciseEntry, in day: WorkoutDay) {
        let after = SessionRest.after(
            ticking: set.id,
            in: SessionRest.exercises(day.orderedExercises,
                                      setTypes: RoutineSetTypes.decode(setTypesData)),
            restSeconds: WatchPlanSettings.resolvedRestSeconds())
        RestTimer.shared.setDone(set.id, after: after, exerciseName: exercise.displayName)
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { day?.name ?? "" },
            set: { newValue in
                let target = day ?? WorkoutQueries.fetchOrCreate(date, in: context)
                target.name = newValue
                try? context.save()
            }
        )
    }

    /// Optional overlay — a day log is complete without ever starting this.
    @ViewBuilder
    private var liveSessionControl: some View {
        if let day, day.isLive {
            HStack {
                Label("Live session", systemImage: "record.circle")
                    .foregroundStyle(Theme.accentText)
                Spacer()
                Button("End") {
                    day.liveEndedAt = .now
                    try? context.save()
                    RestTimer.shared.sessionEnded()
                    Task { await HealthKitManager.shared.syncPending(context: context) }
                }
                .foregroundStyle(Theme.accentText)
            }
            .scaledFont(size: 15, weight: .semibold)
        } else if Calendar.current.isDateInToday(date), day?.liveEndedAt == nil {
            Button {
                let target = day ?? WorkoutQueries.fetchOrCreate(date, in: context)
                target.liveStartedAt = .now
                try? context.save()
            } label: {
                Label("Start live session", systemImage: "play.circle")
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

private struct ExerciseBlock: View {
    @Environment(\.modelContext) private var context
    @AppStorage(PerSideLogging.storageKey) private var perSideRaw = "{}"
    @AppStorage(PlanSides.storageKey) private var planSidesData = Data()
    @AppStorage(RoutineSetTypes.storageKey) private var setTypesData = Data()
    @Bindable var exercise: ExerciseEntry
    let unit: WeightUnit
    let focus: TrainingFocus
    /// During a live session each set can be ticked done, which starts the
    /// rest before the next one.
    var isLive: Bool = false
    /// "Superset A · A1" when the routine it was started from grouped it.
    var groupLabel: GroupLabel? = nil
    /// Each set's heart rate, when an Apple Watch ran the session.
    var heartRates = WorkoutHeartRates()
    /// A set ticked done during a live session; the day decides the rest.
    var onTicked: (SetEntry) -> Void = { _ in }

    @State private var confirmingRemove = false

    /// Whether this lift is being logged a limb at a time: the lifter's own
    /// answer if they have given one, otherwise what the name suggests. The
    /// toggle is offered on every exercise, because the exercise database has
    /// no unilateral column and a name is only ever a guess.
    private var perSide: Bool {
        PerSideLogging.effective(name: exercise.name,
                                 equipment: exercise.equipment, in: perSideRaw)
    }

    /// The coach's prescription this exercise was started from, when it said
    /// something about sides (`PlanSides`). Nil for everything else.
    private var prescription: Prescription? {
        (try? JSONDecoder().decode(PlanSides.self, from: planSidesData))?.logged[exercise.id]
    }

    private var loggedSides: [SetSide?] { exercise.orderedSets.map(\.side) }

    /// A named set from the coach on a lift not logged per side -- one right
    /// set in a bench session -- still needs somewhere to be logged on that
    /// side. Until it is, the L / R choice shows for this exercise without
    /// changing the lifter's per-side preference for the lift.
    private var pendingNamedSide: Bool {
        guard !perSide, let prescription else { return false }
        return prescription.nextSide(after: loggedSides) != nil
    }

    private var showsSide: Bool { perSide || pendingNamedSide }

    /// The bar this lift is loaded on, if it is, for the set editor's plates.
    private var bar: BarKind? {
        BarKind.of(name: exercise.name, equipment: exercise.equipment)
    }

    /// "L 1/3 · R 0/3" against a prescription with sides in it, "L 4/3" when
    /// over; otherwise the plain "L 3 · R 3" whenever sides are showing.
    private var countLabel: String? {
        if let label = prescription?.targetsLabel(logged: loggedSides), !label.isEmpty { return label }
        return showsSide ? exercise.perSideCountLabel : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if let groupLabel {
                        Text(groupLabel.text)
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    // The name opens the lift's own progression — two lines
                    // and the gap between them when it is logged per side.
                    NavigationLink {
                        ExerciseProgressionView(name: exercise.name,
                                                equipment: exercise.equipment)
                            .followsWindowAppearance()
                    } label: {
                        Text(exercise.displayName)
                            .scaledFont(size: 17, weight: .bold)
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)

                    // "L 3 · R 3". A missed side is the failure this whole
                    // feature exists to make visible, so the count sits in
                    // the header rather than waiting to be counted by eye.
                    if let countLabel {
                        Text(countLabel)
                            .font(Theme.detail)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                // Removes the exercise and every set under it, so it asks
                // first. Single sets stay one tap, with Undo instead.
                Button("Remove") { confirmingRemove = true }
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.accentText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Remove \(exercise.displayName)")
                    .confirmationDialog(
                        String(localized: "Remove \(exercise.displayName)?"),
                        isPresented: $confirmingRemove,
                        titleVisibility: .visible
                    ) {
                        Button("Remove Exercise", role: .destructive) { remove() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        let count = exercise.sets.count
                        Text(count == 0
                             ? "This can't be undone."
                             : "Its \(count) sets will be deleted too. This can't be undone.")

                    }
            }

            ProgressionHint(exercise: exercise, unit: unit, bar: bar, perSide: showsSide)

            WarmupLine(exercise: exercise, unit: unit, perSide: showsSide)

            Button {
                perSideRaw = PerSideLogging.setting(
                    !perSide,
                    for: ExerciseKey.make(name: exercise.name, equipment: exercise.equipment),
                    in: perSideRaw)
            } label: {
                Label("Log left and right separately",
                      systemImage: perSide ? "checkmark.square.fill" : "square")
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(perSide ? Theme.accentText : Theme.textSecondary)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A checkbox, so VoiceOver says "switch button, on/off" rather
            // than reading the symbol name.
            .accessibilityLabel("Log left and right separately")
            .accessibilityValue(perSide ? "On" : "Off")
            .accessibilityAddTraits(.isToggle)

            let setTypes = RoutineSetTypes.decode(setTypesData)
            ForEach(Array(exercise.orderedSets.enumerated()), id: \.element.id) { index, set in
                SetRow(index: index + 1, set: set, unit: unit, focus: focus,
                       showsSide: showsSide, bar: bar,
                       kind: setTypes.loggedKind(of: set, at: index),
                       maxBpm: heartRates.maxBpm(of: set.id),
                       restsBefore: isLive ? exercise.displayName : nil,
                       onTicked: { onTicked(set) }) {
                    delete(set, number: index + 1)
                }
            }

            Button("Add set") { addSet() }
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func addSet() {
        // The set before is the best guess there is; the focus only has to
        // answer for the first one, where 5 and 10 are different training
        // decisions. Time and distance are never carried forward — a second
        // interval is rarely the same length as the first, and a wrong number
        // that looks deliberate is worse than an empty field.
        //
        // When sides are being logged, the set before is the *other* limb's,
        // because `nextSide` alternates — which is exactly the "same as last"
        // shortcut the spec asks for: most people match reps across limbs and
        // adjust the weight, so copying and editing beats typing from
        // nothing. One tap more than a normal set, not two.
        //
        // With a coach's prescription, the set lands on the side the next
        // unfilled prescribed set names and takes that set's numbers; past the
        // prescription, or with none, it lands on whichever side is behind and
        // copies the set before, as it always has. The lifter can change both.
        let logged = loggedSides
        let side: SetSide? = showsSide
            ? (prescription?.nextSide(after: logged) ?? exercise.nextSide) : nil
        if let asked = prescription?.setFor(side: side, after: logged) {
            let set = SetEntry(
                orderIndex: exercise.sets.count,
                weightKg: asked.weightKg ?? 0,
                reps: asked.reps ?? 0,
                rpe: asked.rpe,
                durationSec: asked.durationSec,
                distanceMeters: asked.distanceMeters,
                side: side
            )
            exercise.sets.append(set)
            // A sided set from the coach keeps its kind: "30 x 12 L drop".
            if let kind = asked.kind {
                var setTypes = RoutineSetTypes.decode(setTypesData)
                setTypes.loggedKinds[set.id] = kind
                if let data = setTypes.encoded() { setTypesData = data }
            }
        } else {
            let previous = exercise.orderedSets.last
            exercise.sets.append(SetEntry(
                orderIndex: exercise.sets.count,
                weightKg: previous?.weightKg ?? 0,
                reps: previous?.reps ?? focus.defaultReps ?? 0,
                rpe: previous?.rpe,
                side: side
            ))
        }
        save()
    }

    /// One tap, then a few seconds to Undo. Undo rebuilds the set with its
    /// original `id`, `orderIndex` and side, so it lands back in the same place.
    private func delete(_ set: SetEntry, number: Int) {
        let snapshot = SetEntrySnapshot(set)
        RestTimer.shared.setUndone(set.id)
        exercise.sets.removeAll { $0.id == set.id }
        context.delete(set)
        save()
        UndoToastCenter.shared.show(String(localized: "Deleted set \(number)")) { [exercise, context] in
            // The whole exercise may have been removed in the meantime.
            guard exercise.modelContext != nil, !exercise.isDeleted else { return }
            exercise.sets.append(snapshot.restore())
            try? context.save()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func remove() {
        exercise.sets.forEach { RestTimer.shared.setUndone($0.id) }
        exercise.day?.exercises.removeAll { $0.id == exercise.id }
        context.delete(exercise)
        save()
    }

    private func save() {
        try? context.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// "Warmups for 225 lb: 45 x 10 · 90 x 5 · 135 x 3 · 180 x 2" and Add, under
/// the next-weight line (`WarmupSuggestion`). Gone once the exercise has a
/// warm-up, so Add is one tap and the line goes with it.
private struct WarmupLine: View {
    @Environment(\.modelContext) private var context
    @AppStorage(WarmupSuggestion.enabledKey) private var enabled = true
    @AppStorage(Gyms.storageKey) private var gymsData = Data()
    @AppStorage(RoutineSetTypes.storageKey) private var setTypesData = Data()
    @Bindable var exercise: ExerciseEntry
    let unit: WeightUnit
    let perSide: Bool

    var body: some View {
        if enabled, let suggestion = WarmupSuggestion.suggestion(
            for: exercise, gym: Gyms.decode(gymsData).currentGym, unit: unit,
            setTypes: RoutineSetTypes.decode(setTypesData), perSide: perSide) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(suggestion.line)
                    .font(Theme.detail)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Add") {
                    WarmupSuggestion.add(suggestion.steps, to: exercise, unit: unit)
                    try? context.save()
                    WidgetCenter.shared.reloadAllTimelines()
                }
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.accentText)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("Add warmups")
            }
        }
    }
}

/// Every stored field of a deleted `SetEntry`, so Undo can put it back.
private struct SetEntrySnapshot {
    let id: UUID
    let orderIndex: Int
    let weightKg: Double
    let reps: Int
    let rpe: Double?
    let isWarmup: Bool
    let completedAt: Date?
    let durationSec: Int?
    let distanceMeters: Double?
    let side: SetSide?

    init(_ set: SetEntry) {
        id = set.id
        orderIndex = set.orderIndex
        weightKg = set.weightKg
        reps = set.reps
        rpe = set.rpe
        isWarmup = set.isWarmup
        completedAt = set.completedAt
        durationSec = set.durationSec
        distanceMeters = set.distanceMeters
        side = set.side
    }

    func restore() -> SetEntry {
        let set = SetEntry(orderIndex: orderIndex, weightKg: weightKg, reps: reps,
                           rpe: rpe, isWarmup: isWarmup,
                           durationSec: durationSec, distanceMeters: distanceMeters,
                           side: side)
        set.id = id
        set.completedAt = completedAt
        return set
    }
}

/// "1.  325 x 5 @7.5" with an inline editor on tap.
private struct SetRow: View {
    let index: Int
    @Bindable var set: SetEntry
    let unit: WeightUnit
    let focus: TrainingFocus
    /// Whether this lift is logged a limb at a time. Off, this row is exactly
    /// what it has always been — no control, no side in the text.
    var showsSide: Bool = false
    /// The bar the lift is loaded on; the editor shows its plates.
    var bar: BarKind? = nil
    /// Drop or rest-pause, from the routine it was started from. Said after
    /// the side, as Coach and LIFT web say it: "30 x 12 L drop".
    var kind: SetKind? = nil
    /// The highest heart rate the Apple Watch measured around this set, when
    /// the watch ran the session. Nil for every set logged here.
    var maxBpm: Int? = nil
    /// Set during a live session: the row gets a done tick, and ticking it
    /// starts a rest before this exercise's next set. Nil otherwise.
    var restsBefore: String? = nil
    /// Ticked done: the day works out the rest (`SessionRest`). Nil, the tick
    /// starts the Settings rest itself, as it always did.
    var onTicked: (() -> Void)? = nil
    let onDelete: () -> Void

    @Environment(\.modelContext) private var context
    @State private var isEditing = false
    @AppStorage(EffortSetting.key) private var effortRaw = EffortScale.rpe.rawValue
    private var effortScale: EffortScale { EffortSetting.scale(effortRaw) }

    // Field widths grow with the text inside them, so a larger reading size
    // doesn't clip "135.5" to "13…".
    @ScaledMetric(relativeTo: .subheadline) private var narrowField: CGFloat = 62
    @ScaledMetric(relativeTo: .subheadline) private var mediumField: CGFloat = 78
    @ScaledMetric(relativeTo: .subheadline) private var wideField: CGFloat = 86
    @ScaledMetric(relativeTo: .body) private var numberColumn: CGFloat = 22
    @ScaledMetric(relativeTo: .footnote) private var sideBox: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("\(index).")
                    .font(Theme.body)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: numberColumn, alignment: .leading)
                    .accessibilityHidden(true)

                // In the row, not behind a tap on the editor: picking the
                // limb has to cost one tap, and a set already lands on the
                // side with fewer logged, so most of the time it costs none.
                if showsSide { sidePicker }

                Button {
                    isEditing.toggle()
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        // The control beside it already says L or R.
                        Text(set.display(unit: unit, includingSide: !showsSide, effort: effortScale))
                            .scaledFont(size: 16, weight: set.isWarmup ? .regular : .semibold)
                            .foregroundStyle(set.isWarmup ? Theme.textSecondary : Theme.textPrimary)
                        // "max 142 bpm", muted, under the numbers rather than
                        // beside them, so a narrow row with sides and a kind
                        // does not push it off. Nothing beside it either:
                        // shown, never graded.
                        if let maxBpm {
                            Text(HeartRateWords.set(maxBpm: maxBpm))
                                .scaledFont(size: 12)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Set \(index), \(set.display(unit: unit, effort: effortScale))\(set.isWarmup ? ", " + String(localized: "warmup") : "")\(kind.map { ", \($0.label)" } ?? "")\(maxBpm.map { ", \(HeartRateWords.set(maxBpm: $0))" } ?? "")")
                .accessibilityHint(isEditing ? "Closes the editor" : "Edits this set")

                if set.isWarmup {
                    Text("warmup")
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityHidden(true)
                }

                if let kind {
                    Text(kind.label)
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityHidden(true)
                }

                Spacer()

                if restsBefore != nil { doneTick }

                DeleteGlyphButton(accessibilityName: "set \(index)", action: onDelete)
                    .padding(.trailing, -12)
            }

            if isEditing {
                editor
            }
        }
    }

    /// Done, during a live session. `completedAt` is the set's own field, and
    /// it already travels in backups. Ticking starts the rest from Settings;
    /// unticking takes back the rest this set started, and only that one.
    private var doneTick: some View {
        Button {
            if set.completedAt == nil {
                set.completedAt = .now
                if let onTicked {
                    onTicked()
                } else {
                    RestTimer.shared.setDone(set.id, exerciseName: restsBefore,
                                             restSeconds: WatchPlanSettings.resolvedRestSeconds())
                }
            } else {
                set.completedAt = nil
                RestTimer.shared.setUndone(set.id)
            }
            save()
        } label: {
            Image(systemName: set.completedAt == nil ? "circle" : "checkmark.circle.fill")
                .scaledFont(size: 22)
                .foregroundStyle(set.completedAt == nil ? Theme.textSecondary : Theme.accentText)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Set \(index) done")
        .accessibilityValue(set.completedAt == nil ? "Not done" : "Done")
        .accessibilityHint(set.completedAt == nil ? "Starts your rest" : "")
        .accessibilityAddTraits(.isToggle)
    }

    /// Two buttons rather than a `Picker`: a segmented picker cannot express
    /// "neither", and a set logged before this exercise was switched to
    /// per-side has no side at all. Tapping the highlighted side clears it
    /// back to both, so nothing is a one-way door.
    private var sidePicker: some View {
        HStack(spacing: 0) {
            ForEach(SetSide.allCases) { side in
                Button {
                    set.side = set.side == side ? nil : side
                    save()
                } label: {
                    Text(side.shortLabel)
                        .scaledFont(size: 13, weight: .bold)
                        .frame(width: sideBox, height: sideBox)
                        .foregroundStyle(set.side == side ? Theme.onAccent : Theme.textSecondary)
                        .background {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(set.side == side ? Theme.accent : Color.clear)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Theme.textSecondary.opacity(set.side == side ? 0 : 0.6), lineWidth: 1)
                        }
                        // 26pt to look at, 44pt to hit.
                        .frame(minWidth: 40, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(side.displayName)
                .accessibilityAddTraits(set.side == side ? .isSelected : [])
            }
        }
    }

    /// Only the fields the focus asks for. Nothing already stored is dropped:
    /// a set logged under Hyrox keeps its distance when the day is switched to
    /// Bodybuilding, the editor just stops offering it, and `display` still
    /// shows it.
    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Side by side when it fits; at large text sizes the Warmup
            // toggle drops under the fields instead of pushing them off-card.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 8) {
                    loadFields
                    Spacer(minLength: 0)
                    warmupToggle
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .bottom, spacing: 8) { loadFields }
                    warmupToggle
                }
            }

            if let bar, focus.showsWeight {
                PlateLine(weightKg: set.weightKg, bar: bar, unit: unit)
            }

            if focus.showsTime || focus.showsDistance {
                HStack(alignment: .bottom, spacing: 8) {
                    if focus.showsTime {
                        labeled("time") {
                            TextField("mm:ss", text: durationBinding)
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.center)
                                .scaledFont(size: 15)
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: mediumField)
                                .padding(.vertical, 7)
                                .background {
                                    RoundedRectangle(cornerRadius: 7).stroke(Self.fieldStroke, lineWidth: 1)
                                }
                                .accessibilityLabel("Time, minutes and seconds")
                        }
                    }
                    if focus.showsDistance {
                        field("meters", value: Binding(
                            get: { set.distanceMeters ?? 0 },
                            set: { set.distanceMeters = $0 == 0 ? nil : $0; save() }
                        ), width: wideField, decimal: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.leading, 32)
    }

    @ViewBuilder
    private var loadFields: some View {
        if focus.showsWeight {
            field(unit.abbreviation, value: weightBinding, width: mediumField, decimal: true)
        }
        if focus.showsWeight && focus.showsReps {
            separator("x")
        }
        if focus.showsReps {
            field("reps", value: Binding(
                get: { Double(set.reps) },
                set: { set.reps = Int($0); save() }
            ), width: narrowField, decimal: false)
        }
        if focus.showsRPE {
            // "RPE", or "RIR" with Show effort as RIR on: a typed RIR stores
            // 10 - RIR, and RPE is what is saved either way (`EffortSetting`).
            if effortScale == .rpe { separator("@") }
            labeled(Effort.label(effortScale)) {
                TextField(Effort.label(effortScale), value: Binding(
                    get: { EffortSetting.fieldValue(rpe: set.rpe, scale: effortScale) },
                    set: { set.rpe = EffortSetting.rpe(fromField: $0, scale: effortScale); save() }
                ), format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .scaledFont(size: 15)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: narrowField)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: 7).stroke(Self.fieldStroke, lineWidth: 1)
                }
                .accessibilityLabel(effortScale == .rir ? String(localized: "RIR, reps in reserve") : "RPE")
            }
        }
    }

    private var warmupToggle: some View {
        Button(set.isWarmup ? "Working" : "Warmup") {
            set.isWarmup.toggle()
            save()
        }
        .scaledFont(size: 13, weight: .semibold)
        .foregroundStyle(Theme.textSecondary)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityLabel(set.isWarmup ? "Mark as working set" : "Mark as warmup set")
    }

    /// "x" between weight and reps, "@" before RPE. Decorative: each field
    /// carries its own label.
    private func separator(_ glyph: String) -> some View {
        Text(glyph)
            .foregroundStyle(Theme.textSecondary)
            .padding(.bottom, 8)
            .accessibilityHidden(true)
    }

    /// A small visible caption over a field. The field's value is never
    /// empty (it shows 0), so a placeholder alone was never seen at all.
    private func labeled<Content: View>(_ label: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .center, spacing: 3) {
            Text(label)
                .scaledFont(size: 12)
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            content()
        }
    }

    /// Field outlines at 3:1 or better against the card (WCAG 1.4.11);
    /// `Theme.hairline` was about 1.4:1, so the boxes all but disappeared.
    private static let fieldStroke = Theme.textSecondary.opacity(0.75)

    /// Text rather than a number, because "1:30" is how a ninety-second
    /// interval is written. An unparseable string clears the field instead of
    /// storing a zero — a set that was never timed is not a zero-second set.
    private var durationBinding: Binding<String> {
        Binding(
            get: { set.durationSec.map { SetMetrics.clock($0) } ?? "" },
            set: { set.durationSec = SetMetrics.parseDuration($0); save() }
        )
    }

    private var weightBinding: Binding<Double> {
        Binding(
            get: { unit.fromKilograms(set.weightKg) },
            set: { set.weightKg = unit.toKilograms($0); save() }
        )
    }

    private func field(_ prompt: String, value: Binding<Double>,
                       width: CGFloat, decimal: Bool) -> some View {
        labeled(prompt) {
            TextField(prompt, value: value, format: .number)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .multilineTextAlignment(.center)
                .scaledFont(size: 15)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: width)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: 7).stroke(Self.fieldStroke, lineWidth: 1)
                }
                .accessibilityLabel(Self.spokenName(prompt))
        }
    }

    private static func spokenName(_ prompt: String) -> String {
        switch prompt {
        case "lb": String(localized: "Weight, pounds")
        case "kg": String(localized: "Weight, kilograms")
        case "reps": String(localized: "Reps")
        case "RPE": "RPE"
        case "meters": String(localized: "Distance, meters")
        default: prompt
        }
    }

    private func save() {
        try? context.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Run/Hike for the selected day, alongside "See all" for full history.
/// Kept a peer to the strength `DayEditor` rather than a `TrainingFocus`
/// chip since a day can have both a lift and a run.
private struct OutdoorDaySection: View {
    let date: Date
    @AppStorage("distanceUnit") private var unitRaw = DistanceUnit.miles.rawValue
    /// The run being recorded lives in `ActiveRun`, not here or in the screen:
    /// the screen can be closed, rebuilt (a light/dark switch does it) or left
    /// by switching tabs and the run goes on -- see `OutdoorRecording`.
    @Environment(ActiveRun.self) private var activeRun

    @Query private var activities: [OutdoorActivity]

    private var unit: DistanceUnit { DistanceUnit(rawValue: unitRaw) ?? .miles }

    init(date: Date) {
        self.date = date
        let start = Calendar.current.startOfDay(for: date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
        _activities = Query(
            filter: #Predicate<OutdoorActivity> { $0.startedAt >= start && $0.startedAt < end },
            sort: \OutdoorActivity.startedAt
        )
    }

    // One run at a time: the card says which one is recording.
    @ViewBuilder private var startButtons: some View {
        startButton(.run, "Run", systemImage: "figure.run")
        startButton(.walk, "Walk", systemImage: "figure.walk")
        startButton(.hike, "Hike", systemImage: "figure.hiking")
    }

    private func startButton(_ type: OutdoorActivityType, _ title: LocalizedStringKey,
                             systemImage: String) -> some View {
        Button { activeRun.start(type) } label: {
            Label(title, systemImage: systemImage)
        }
        .disabled(activeRun.recording != nil)
        .opacity(activeRun.recording != nil ? 0.4 : 1)
    }

    private var seeAll: some View {
        NavigationLink("See all") {
            OutdoorActivityListView()
                .followsWindowAppearance()
        }
        .foregroundStyle(Theme.textSecondary)
    }

    var body: some View {
        LiftCard(title: String(localized: "Outdoor")) {
            // "See all" drops under the three buttons when they cannot share a
            // line without breaking a word ("Senderismo" in Spanish).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    startButtons
                    Spacer()
                    seeAll
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 16) { startButtons }
                    seeAll
                }
            }
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(Theme.accentText)

            ForEach(activities) { activity in
                NavigationLink {
                    OutdoorActivityReviewView(activity: activity)
                        .followsWindowAppearance()
                } label: {
                    HStack {
                        Text(activity.activityType.displayName)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(String(format: "%.2f %@", unit.fromMeters(activity.distanceMeters), unit.abbreviation))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .scaledFont(size: 15)
                }
            }
        }
        // A full-screen cover has no swipe to dismiss, so Cancel, Finish and
        // Back to LIFT are the only ways out. Closing the screen ends nothing:
        // the run is `ActiveRun`'s and the Train card shows it. Cancel and
        // Finish end it there.
        .fullScreenCover(item: Binding(
            get: { activeRun.isScreenShown ? activeRun.recording : nil },
            set: { if $0 == nil { activeRun.isScreenShown = false } }
        )) { recording in
            NavigationStack {
                OutdoorActivityRecordingView(recording: recording)
            }
        }
        .fullScreenCover(item: Bindable(activeRun).justFinished) { activity in
            NavigationStack {
                OutdoorActivityReviewView(activity: activity)
            }
        }
    }
}

/// The space under Outdoor: the newest route, drawn without a map, and the best distance,
/// time and pace for each kind of activity. All-time rather than the selected
/// day's, so it is still there on a rest day.
private struct OutdoorHighlights: View {
    @AppStorage("distanceUnit") private var unitRaw = DistanceUnit.miles.rawValue
    @Environment(\.modelContext) private var context
    @Environment(ActiveRun.self) private var activeRun
    @Query(sort: \OutdoorActivity.startedAt, order: .reverse) private var activities: [OutdoorActivity]
    @State private var finishFailed = false
    /// VO2 max lines, asked once per appearance of each card and held here:
    /// the live card redraws every second and must not ask Health each time.
    /// The last route's is the newest estimate on or before that run's end.
    @State private var liveVO2: String?
    @State private var lastVO2: String?

    private var unit: DistanceUnit { DistanceUnit(rawValue: unitRaw) ?? .miles }

    var body: some View {
        let last = OutdoorRecords.lastRoute(in: activities)
        let lastEnd = last.flatMap { VO2MaxLookup.endDate(of: $0) }
        let bests = OutdoorRecords.bests(in: activities)

        if let recording = activeRun.recording {
            liveCard(recording)
        } else if let last {
            LiftCard(title: String(localized: "Last route")) {
                NavigationLink {
                    OutdoorActivityReviewView(activity: last)
                        .followsWindowAppearance()
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        RouteMap(points: last.routePoints.map {
                            OutdoorShareCoordinate(latitude: $0.latitude, longitude: $0.longitude)
                        })
                        .frame(height: 180)

                        HStack {
                            Text(last.activityType.displayName)
                                .foregroundStyle(Theme.textPrimary)
                            Text(last.startedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                        }
                        .scaledFont(size: 15, weight: .semibold)

                        HStack(spacing: 0) {
                            stat(String(localized: "Distance"), OutdoorRecords.distanceText(last.distanceMeters, unit: unit))
                            stat(String(localized: "Time"), last.duration.map(OutdoorRecords.durationText) ?? "—")
                            stat(String(localized: "Pace"), last.distanceMeters >= OutdoorRecords.minimumPaceDistanceMeters
                                 ? last.averagePaceSecondsPerMeter.map { OutdoorRecords.paceText($0, unit: unit) } ?? "—"
                                 : "—")
                        }

                        if let heartRate = RunHeartRateWords.line(for: last) {
                            heartRateLines(heartRate)
                        }
                        if let lastVO2 { vo2Line(lastVO2) }
                    }
                }
                .buttonStyle(.plain)
            }
            // Keyed by the run's end, a plain date: nothing reads the model
            // after the wait, so a run deleted meanwhile is never touched.
            .task(id: lastEnd) {
                lastVO2 = nil
                guard let lastEnd else { return }
                let line = await VO2MaxLookup.line(onOrBefore: lastEnd, history: HealthKitManager.shared)
                if !Task.isCancelled { lastVO2 = line }
            }
        }

        if bests.isEmpty {
            LiftCard(title: String(localized: "Personal bests")) {
                Text("Your last route and your best distance, time and pace show up here after your first run, walk or hike.")
                    .scaledFont(size: 15)
                    .foregroundStyle(Theme.textSecondary)
            }
        } else {
            LiftCard(title: String(localized: "Personal bests")) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(bests, id: \.type) { best in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(best.count == 1 ? String(localized: "\(best.type.displayName) · 1 activity")
                                                 : String(localized: "\(best.type.displayName) · \(best.count) activities"))
                                .scaledFont(size: 15, weight: .semibold)
                                .foregroundStyle(Theme.textPrimary)
                            HStack(spacing: 0) {
                                stat(String(localized: "Farthest"), best.longestDistanceMeters.map { OutdoorRecords.distanceText($0, unit: unit) } ?? "—")
                                stat(String(localized: "Longest"), best.longestDuration.map(OutdoorRecords.durationText) ?? "—")
                                stat(String(localized: "Fastest pace"), best.fastestPaceSecondsPerMeter.map { OutdoorRecords.paceText($0, unit: unit) } ?? "—")
                            }
                        }
                    }
                }
            }
        }
    }

    /// The run in progress, in the place of Last route. It reads the same
    /// `LiveRunStats` as the full screen; the map redraws as points arrive, the
    /// numbers once a second.
    private func liveCard(_ recording: OutdoorRecording) -> some View {
        LiftCard(title: String(localized: "Recording · \(recording.activityType.displayName)")) {
            VStack(alignment: .leading, spacing: 10) {
                RouteMap(points: recording.tracker.points.map {
                    OutdoorShareCoordinate(latitude: $0.latitude, longitude: $0.longitude)
                })
                .frame(height: 180)

                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let stats = LiveRunStats.compute(points: recording.tracker.points,
                                                     startedAt: recording.startedAt,
                                                     now: timeline.date)
                    HStack(spacing: 0) {
                        stat(String(localized: "Time"), stats.elapsedText)
                        stat(String(localized: "Distance"), stats.distanceText(unit: unit))
                        stat(String(localized: "Pace"), stats.paceText(unit: unit))
                    }
                    // Inside the once-a-second timeline and handed its date, so
                    // the number goes at ten seconds of silence without any
                    // other state changing.
                    liveExtras(now: timeline.date)
                }

                HStack(spacing: 12) {
                    Button { activeRun.open() } label: {
                        Text("Open").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)

                    // Saves, so not red. Off while Finish waits on Health.
                    Button { finish() } label: {
                        Text("Finish").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(activeRun.isFinishing)
                }
                .scaledFont(size: 15, weight: .semibold)
            }
        }
        // The newest estimate, asked once while this card is up. A strap or
        // watch is not needed; no estimate is no line.
        .task(id: recording.startedAt) {
            liveVO2 = nil
            let line = await VO2MaxLookup.line(onOrBefore: .now, history: HealthKitManager.shared)
            if !Task.isCancelled { liveVO2 = line }
        }
        .alert("Couldn't save this \(recording.activityType.displayName.lowercased())", isPresented: $finishFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Still recording, and the route so far is kept. Try Finish again.")
        }
    }

    /// Heart rate under the live numbers: `142 bpm` and, small, where it came
    /// from. Nothing at all when this run has no source. No zones, no color.
    @ViewBuilder
    private func liveExtras(now: Date) -> some View {
        if let line = activeRun.liveHeartRate(now: now) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.number)
                    .scaledFont(size: 16, weight: .semibold).monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                Text(line.source)
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
        // Held in state, not asked here: this runs every second.
        if let liveVO2 { vo2Line(liveVO2) }
    }

    /// `VO2 max 46.2 · Nov 8`. Plain words: no zone, no color.
    private func vo2Line(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 12)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func finish() {
        // The review opens from `ActiveRun.justFinished`.
        Task { @MainActor in
            do {
                _ = try await activeRun.finish(in: context)
            } catch ActiveRun.FinishError.notRecording {
                // A second tap after the first saved, or a Cancel that won.
            } catch {
                finishFailed = true
            }
        }
    }

    /// `Avg 141 · Max 168 bpm` and, small, where it came from.
    private func heartRateLines(_ line: (summary: String, source: String?)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.summary)
                .scaledFont(size: 16, weight: .semibold).monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
            if let source = line.source {
                Text(source)
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .scaledFont(size: 12)
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .scaledFont(size: 16, weight: .semibold).monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)    .accessibilityElement(children: .combine)
    }
}
