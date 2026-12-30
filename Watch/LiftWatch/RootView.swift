import LiftFace
import LiftKit
import LiftSync
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var session: WorkoutSessionModel
    @EnvironmentObject private var outdoorRecorder: OutdoorActivityRecorder
    @State private var path: [FaceDestination] = []
    @EnvironmentObject private var outdoorLibrary: OutdoorActivityLibrary
    /// The pager's page, for the live workout only (cleared when it changes or ends).
    @State private var pageChoice = WorkoutPageChoice<WorkoutView.Page>()
    @State private var startPage: StartPagerPage = .face

    var body: some View {
        NavigationStack(path: $path) {
            // An in-progress outdoor recording takes priority: once
            // `start(type:)` is called, `activity` stays non-nil (even right
            // after `finish()`, until `OutdoorActivityView` resets it) so
            // this is the state that should own the screen.
            //
            // Routed through `WatchRoute` so a finished workout always lands
            // back on the start screen (tested in LiftKit's WatchRouteTests).
            Group {
                switch WatchRoute.resolve(draft: session.draft,
                                          isRecordingOutdoor: outdoorRecorder.activity != nil) {
                case .outdoorActivity:
                    OutdoorActivityView()
                case .start:
                    // The LIFT Face over the start list, as a vertical pager. No
                    // session runs here, so the face is the day.
                    TabView(selection: $startPage) {
                        LiftFaceView(path: $path, openWorkout: {}).tag(StartPagerPage.face)
                        StartWorkoutView().tag(StartPagerPage.start)
                    }
                    .tabViewStyle(.verticalPage)
                    // A run that did not reach Health says so on the start page, one
                    // page below where Finish lands: open there while it is pending.
                    .onChange(of: outdoorLibrary.failedExport != nil, initial: true) { _, pending in
                        startPage = StartPagerPage.landing(failedExportPending: pending)
                    }
                case .workout:
                    WorkoutView(path: $path, chosen: $pageChoice.chosen)
                }
            }
            // On the stack's own content, or SwiftUI ignores it.
            .navigationDestination(for: FaceDestination.self) { destination in
                switch destination {
                case .log: RecentFoodsListView()
                }
            }
        }
        .onChange(of: session.draft?.id, initial: true) { _, id in
            pageChoice.observe(draftID: id)
        }
        // A complication's tap. It is only a request: `WatchLinkAction` says whether
        // it can be honoured, and a recording or a lift is never interrupted.
        .onOpenURL { url in
            guard let link = WatchLink(url: url) else { return }
            let route = WatchRoute.resolve(draft: session.draft,
                                           isRecordingOutdoor: outdoorRecorder.activity != nil)
            switch WatchLinkAction.resolve(link, route: route) {
            case .ignore: break
            case .pushLog: path = [.log]
            case .showWorkout: pageChoice.chosen = nil   // the default page: Now, or the exercise list
            }
        }
    }
}

struct StartWorkoutView: View {
    @EnvironmentObject private var session: WorkoutSessionModel
    @EnvironmentObject private var outdoorRecorder: OutdoorActivityRecorder
    @EnvironmentObject private var outdoorLibrary: OutdoorActivityLibrary
    @State private var focus: TrainingFocus = .bodybuilding
    @State private var retrying = false

    var body: some View {
        List {
            // A finished run whose Health export failed. Shown here because
            // this is where Finish lands; the recording screen that used to
            // carry the message is gone before the export settles.
            if let failed = outdoorLibrary.failedExport {
                Section {
                    Text("Your \(failed.activityType.displayName.lowercased()) is saved on the watch, but didn't reach Health.")
                        .font(.caption2)
                        .foregroundStyle(DclTheme.accentText)
                        // Explicit ground so the caption's contrast is the verified
                        // 4.69:1 on surface, not whatever the system platter is.
                        .listRowBackground(DclTheme.surface)
                    Button(retrying ? "Trying…" : "Try Again") {
                        retrying = true
                        Task {
                            await outdoorLibrary.retryFailedExport()
                            retrying = false
                        }
                    }
                    .disabled(retrying)
                    Button("Not Now") { outdoorLibrary.dismissFailedExport() }
                        .disabled(retrying)
                }
            }

            // Today's plan, when the phone has pushed one. Everything below
            // it is unchanged: a day with no plan is the free-entry flow this
            // app has always had, in the same place on the same screen.
            if let plan = session.todaysPlan {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plan.name)
                            .font(.headline)
                            .lineLimit(2)
                        Text("\(plan.exercises.count) exercises · \(plan.totalSetCount) sets")
                            .font(.caption2)
                            .foregroundStyle(DclTheme.muted)
                        Text(plan.source.displayName)
                            .font(.caption2)
                            .foregroundStyle(DclTheme.accent2Text)
                    }
                    // Readable sage is 5.03:1 on surface; pin the row to it.
                    .listRowBackground(DclTheme.surface)
                    Button("Start Plan") {
                        session.startPlannedWorkout()
                    }
                } header: {
                    Text("Today")
                }
            }

            Section {
                Picker("Focus", selection: $focus) {
                    ForEach(TrainingFocus.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
            }
            Section {
                Button("Start Workout") {
                    session.startWorkout(named: focus.displayName, focus: focus)
                }
                // Asking is cheap and the answer is queued by the OS, so this
                // works with the phone in a locker — it just arrives later.
                Button(session.todaysPlan == nil ? "Get Today's Plan" : "Refresh Plan") {
                    session.requestPlan(force: true)
                }
            }
            Section {
                Button("Start Run") {
                    outdoorRecorder.start(type: .run)
                }
                Button("Start Hike") {
                    outdoorRecorder.start(type: .hike)
                }
            }
            Section {
                // The phone's list, by aisle, to tick in the store.
                NavigationLink(ShoppingWatchWords.title) {
                    ShoppingListView()
                }
                NavigationLink("Log Food") {
                    RecentFoodsListView()
                }
                NavigationLink("All Foods") {
                    FoodSearchView()
                }
                NavigationLink("Export Foods") {
                    ExportFoodsView()
                }
            }
        }
        .navigationTitle("LIFT")
    }
}
