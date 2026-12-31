# LIFT for Apple Watch

The watch app is LIFT for iPhone's companion. It is built by this repo's
`project.yml` as the `LiftWatch` target and ships inside the iPhone app, at
`Lift.app/Watch/LiftWatch.app`, under the iPhone app's version. It lived in
`dugcanlift-lift-watch` as a standalone `WKWatchOnly` app (`com.dugcanlift.watch`)
until 2026-09 and moved here with its history (`git blame` on a file here
follows it back through the subtree merge).

- `LiftWatch/` — the watchOS app target: SwiftUI views plus
  `PhoneSyncTransport`, the only file that touches `WatchConnectivity`, and
  the app's own `PrivacyInfo.xcprivacy`.
- `LiftWatchKit/` — Swift package (package `LiftWatchKit`; it is not named
  `LiftKit` because dugcanlift-kit's package already is, and Xcode would take
  one for an override of the other). Two products:
  - `LiftSync` — the WatchConnectivity wire types: `SyncEnvelope`,
    `FoodLogPayload`, `WorkoutPlan` and its parts, `SessionHeartRate`,
    `RecentFoodsSnapshot`, `WatchFood`. **Both apps compile this one copy**:
    the iPhone app links `LiftSync` alone, the watch gets it through `LiftKit`.
  - `LiftFace` — what the face knows and says, with no view in it: the day
    ledger (`DayLedger`, `DayLedgerStore`), the day and the workout as lines
    (`DayFace`, `WorkoutFaceSnapshot`, `FaceState`), the timeline a
    complication is handed (`FaceTimeline`), `FaceWords`, `StepsResolver`,
    `WatchLink`. The extension links this and `LiftSync` only.
  - `LiftKit` — the watch's domain: `WorkoutDraft`, revision-based
    reconciliation (`WorkoutStore`), the offline edit queue (`SyncOutbox`),
    `RestTimer`, the guided session (`GuidedSession`, `PlanDisplay`), the
    food library, the standalone food log and its QR export, outdoor
    activities, `PlanRequestGate`, and `WatchRoute` (which top-level screen
    shows, so a finished workout always returns to the start screen).

  Unit tested with `swift test`, no simulator (`make watch-test`).
- `LiftWatchWidgets/` — the WidgetKit extension `LiftWatchWidgets` (see "The
  LIFT Face" below): the `LiftToday` and `LiftSteps` complications.
- `FaceShared/` — the SwiftUI lines (`DayLinesView`, `WorkoutLinesView`) and
  the HealthKit steps query, compiled into both the watch app and the extension
  so the two draw the same words the same way.
- `docs/` — the watch-face complications design and plan (2026-09-13,
  built as `LiftWatchWidgets`, see "The LIFT Face" below). Written while the app lived in
  `dugcanlift-lift-watch`, so their paths (`apple/...`, `LiftWatch.xcodeproj`)
  are that repo's: `apple/LiftKit` is `Watch/LiftWatchKit` here, and the
  build is `make watch`.
- `contracts/` — `workout-sync.schema.json`,
  `recent-foods-snapshot.schema.json` and `shopping-list.schema.json`, the wire
  contract between the two apps.
  `LiftSyncTests/SchemaConformanceTests` reads them from here and checks the
  Swift types against them in both directions. Wear OS has no phone transport
  and never used them; if it ever gets one, copy them and pin the copy.

## Building

From the repo root:

```sh
make watch-test     # the package's tests (also part of make test)
make watch          # build the LiftWatch scheme for the watch simulator
make watch-run      # run LIFT on the iPhone simulator and the watch paired with it
make device-build   # a device build of the iPhone app, watch app embedded
make watch-device   # install that embedded watch app on the real paired watch
make signing        # which entitlements each target signs with on the free team
```

The product is `LiftWatch.app`, named after its target, and the watch shows
LIFT (`CFBundleDisplayName`). It was `LIFT.app` until the first App Store
archive, which failed because `LIFT.app.dSYM` and `Lift.app.dSYM` are one name
on a case-insensitive disk.

**The simulator does not install an embedded watch app by itself.** A real
iPhone's Watch app installs it on the paired watch (automatically, or from
"Available Apps"); the simulator does not, so `make watch-run` does what Xcode
does and runs `simctl install <watch> Lift.app/Watch/LiftWatch.app`. The watch
simulator is the one paired with `$(SIM)`: `WCSession` only connects a pair.

## Identity, signing and versions

- Bundle id `com.dugcanlift.lift.watchkitapp`, a child of the iPhone app's
  `com.dugcanlift.lift`, named in `WKCompanionAppBundleIdentifier`. Being the
  companion is what makes the two `WCSession` peers; a watch-only app with its
  own id is not, and nothing either side sent to the other ever arrived.
- `WKRunsIndependentlyOfCompanionApp` is set: the app installs and works with
  no iPhone nearby (it logs food from its own library and records runs).
- One version. The watch target sets no `MARKETING_VERSION` or
  `CURRENT_PROJECT_VERSION` of its own, and every Info.plist in the project
  reads those two settings: App Store validation rejects an embedded watch app
  whose version differs from its container's.
- Entitlements: HealthKit, and an App Group of the watch's own,
  `group.com.dugcanlift.watch` (the watch and its complications only; the watch
  still shares no group with the phone). Nothing a free Personal Team cannot
  sign, and WatchConnectivity needs no entitlement. `Config/LiftWatch-free.entitlements`
  and `Config/LiftWatchWidgets-free.entitlements` are the files the free-team
  signing path uses (`FREE_TEAM_ENTITLEMENTS`); `make signing` shows every
  target and the file it signs with. `PermissionPinTests` pins all four files.
- HealthKit authorization belongs to a bundle id, so the move from
  `com.dugcanlift.watch` asks for it again on first launch. Workouts already
  saved stay in Health.
- A new bundle id is a new sandbox: the old app's `UserDefaults` (its
  standalone food log above all) do not carry over. Export it by QR code from
  the old app before deleting it.

## How it talks to the phone

`SyncEnvelope` over `WCSession`, both directions, plus the recent-foods snapshot
as application context:

| What | Direction | How |
|---|---|---|
| `PLAN_REQUEST` | watch -> phone | `sendMessage` if reachable, else `transferUserInfo`; at most one per 10 s from automatic triggers (`PlanRequestGate`) |
| `PLAN_PUSHED` | phone -> watch | `sendMessage` if reachable, else `transferUserInfo`; on the phone's activation, on request, and when a coach's plan is accepted or a routine is sent from Routines |
| Recent foods | phone -> watch | `updateApplicationContext`, with per-100 g macros where the phone knows them |
| `FOOD_LOGGED` | watch -> phone | `sendMessage` if reachable, else `transferUserInfo` |
| `WORKOUT_SYNC_ACK` for a food | phone -> watch | as `PLAN_PUSHED`; takes the food out of the standalone log |
| `SESSION_FINISHED` (carrying the whole workout) | watch -> phone | `sendMessage` if reachable, else `transferUserInfo`; stays in `SyncOutbox` and `UnsentSessionLog` until acknowledged |
| `WORKOUT_SYNC_ACK` for a session | phone -> watch | as `PLAN_PUSHED`; takes the session out of `UnsentSessionLog` |
| `WORKOUT_EDITED`, `OUTDOOR_ACTIVITY_FINISHED` | watch -> phone | `transferUserInfo` via `SyncOutbox` |

**`transferUserInfo` never arrives between simulators**, in either direction.
Apple DTS says the watchOS Simulator does not support it, and the spike's
`wcd` traces show the payload reaching the peer's daemon and being dropped
there. On a simulator pair only `sendMessage` and application context are
seen to work; the queued path needs real devices. That is why a DEBUG build
still accepts one envelope from the launch environment, delivered through the
same `receive(_:)` the transport calls:

```sh
SIMCTL_CHILD_LIFT_SYNC_ENVELOPE="$(cat plan.json)" \
  xcrun simctl launch "Apple Watch Ultra 4 (49mm)" com.dugcanlift.lift.watchkitapp
```

## Architecture

The watch may create, retain, edit and later synchronize a workout without a
live phone connection. The domain contract preserves stable workout, exercise
and set ids. A workout snapshot is revisioned; a receiver inserts an unknown id,
accepts a newer revision, ignores an older one, treats an identical revision as
idempotent, and acknowledges the accepted revision.

- `WorkoutDraft` — every mutation that changes state goes through one `commit`
  path, so exactly one thing bumps `revision`.
- `WorkoutStore.apply(_:)` — the reconciliation rule above, as a pure function
  returning `ReconcileOutcome` (`inserted` / `accepted` / `ignored` /
  `idempotent`); only a stored outcome produces an acknowledgement.
- `SyncOutbox` — queues local edits while the phone is unreachable, collapsing
  to the newest revision per workout, and clears an entry once its revision is
  acknowledged.

### The guided session

A plan is what the watch is meant to lift today; a `WorkoutDraft` is what was
actually lifted. The two never merge: training against a plan builds an
ordinary draft, so revisions, `SyncOutbox` and `SESSION_FINISHED` behave exactly
as they do for a workout typed in from nothing, and **a session with no plan is
the free-entry flow unchanged**.

- `WorkoutPlan` is the `plan` payload of `PLAN_PUSHED`. `PLAN_REQUEST` is a bare
  envelope asking for the current one. Identity is the envelope's: `workoutId`
  is the plan's id and `revision` the plan's revision, so the reconciliation
  rule covers a re-push with no new machinery.
- **Every prescribed field is optional.** `PrescribedSet.weightKg` is `Double?`
  where `DraftSet.weightKg` is a plain `Double`, because PLAN-FORMAT's
  `[null, 5]` is "five reps, you pick the weight" and a blank must never reach
  a wrist as a zero. `headline(unit:)` renders that as "5 reps", and a set
  prescribing nothing at all as "—".
- `GuidedSession` holds position only: which exercise, which set of it, which
  side that set is for, and what to do when one is logged.
- **A coach's sides reach the wrist** (PLAN-FORMAT.md "Sides"). A
  `PlanExercise` can be `eachSide` -- every prescribed set done on both sides,
  so "3 x 8 each side" is three prescribed rows and six sets -- and a
  `PrescribedSet` can name a `side`. Both are **omitted** when they say
  nothing, never `false` and never `"both"`, so a plan without sides is byte
  for byte what the build before them wrote; `WatchPlanRevisions` hashes the
  payload, and one stray key would re-push every plan once. The Now screen
  reads `3/6 - L` and `30 x 8 - L` (with a middle dot), Log Set offers the
  phone's own two-button L / R control, and `DraftSet.side` records the limb
  the set was actually done on -- **absent is both, forever**, the phone's own
  rule and its own two words (`PlanSide`).
  *Which* side is next is LIFT for iPhone's rule, ported: the first prescribed
  sided set the log has not filled, then whichever side is behind, left
  breaking a tie -- so an each-side exercise alternates L, R, L, R, and a
  named-side set on an exercise that is not each side stops asking about sides
  once it is logged. `GuidedSessionTests` pins all of it, including that a
  plan with no sides behaves exactly as before.
- **So do a coach's set types** (PLAN-FORMAT.md "Set types"). A `PlanExercise`
  can carry a `group` -- adjacent exercises with the same positive integer are
  a superset (two) or a circuit (three or more), done round by round -- and a
  `PrescribedSet` a `kind`, `drop` or `restPause`. Both are **omitted** when
  they say nothing, so a plan without them is byte for byte unchanged. Both are
  read leniently: anything but a positive integer is not grouped, an unknown
  kind is straight, and an exercise's first set is straight whatever arrived
  (`PlanExercise.kind(ofSet:)`). The Now screen heads a grouped exercise
  "Superset A · A1" (also on the exercise list), and the position line reads
  `2/4 - drop` or `5/6 - L rest-pause` (with middle dots): side then kind, as
  the phone reads a set. The order and the rest are LIFT for iPhone's
  `SessionRest`, ported into `GuidedSession`: one prescribed row of each member
  per round, skipping one that has run out; no rest inside a round, with "Next:
  Seated Cable Rows" on the Now screen; none before a drop set ("Drop set
  next"); 15 seconds before rest-pause; otherwise the rest the set prescribed.
  An each-side member does both sides in its round. `PlanGrouping` is the
  port of the phone's `ExerciseGrouping` labels, and `SetTypesSessionTests`
  pins it all.
- `LiftingSessionRecorder` runs an `HKWorkoutSession` of
  `.traditionalStrengthTraining` with an `HKLiveWorkoutBuilder`, which
  surfaces current, average and maximum heart rate and saves the workout with
  its samples. Only one `HKWorkoutSession` may be live at a time, which the UI
  guarantees: an outdoor recording owns the whole screen.

### Back to the phone

A set logged on the wrist has to become a set on the phone, and the phone may
not have been reachable for a single one of them.

- **`SESSION_FINISHED` carries the whole workout** (`FinishedSession`): every
  exercise in order, every set with its weight in kilograms, reps, RPE, warmup
  flag, side and completion time, the local day it belongs to, the focus, and
  the session's average and maximum heart rate. One message, one
  reconciliation.
- **Not a streamed `SET_LOGGED`.** The schema left room for one and the spec
  called it optional. A phone in a locker is not reachable, so every streamed
  message would be lost and only the queued transport would carry anything --
  and the offline path is the one that has to work. `WORKOUT_EDITED` still
  goes per edit and is still only a notification.
- **Identity is the envelope's**, as a plan's is: `workoutId` is the session's
  id and `revision` the draft's revision. A resend, a queued copy arriving
  second and a later edit all reconcile under "newer revision wins".
- **It takes the fast path when there is one.** `sendMessage` to a phone
  that is awake, so the workout is there when the lifter picks it up, and
  `transferUserInfo` otherwise -- the same two-step a food takes. Sending it
  twice is safe: the phone stores a session id once and acknowledges it again.
- **`UnsentSessionLog` keeps it until the phone says it has it.**
  `WorkoutStore` and `SyncOutbox` are in memory and die with the app;
  `transferUserInfo` returns normally with no iPhone ever paired, and its queue
  cannot be read back. So a finished session is written to `UserDefaults`
  before it is handed to any transport, re-offered on every launch and every
  reachability change, and removed only by a `WORKOUT_SYNC_ACK` under its id --
  the rule `StandaloneFoodLog` already follows for food, including that
  retention is bounded by count and never by a date.

### Food

- `RecentFoodsSnapshot` is a replace-in-place cache the phone pushes;
  `RecentFoodsSnapshotStore` keeps the last one.
- `WatchFoodLibrary` bundles the PWA's `foods.json` (7,793 USDA SR Legacy
  records, public domain), so a watch that has never met a phone can log food.
- `StandaloneFoodLog` retains every food logged here, up to 200, never by age,
  until the lifter exports it as QR codes (`StandaloneExport`, `QRCodeImage`:
  Core Image does not exist on watchOS) for the web app to scan. It is
  separate from `SyncOutbox` because `transferUserInfo` returns normally even
  with no iPhone ever paired, and the watch cannot read the OS queue back.
- **A food the phone has stored leaves that log.** A food logged from the
  phone's recent list goes to the phone as `FOOD_LOGGED` and into the log. The
  phone stores each food id once and answers with a `WORKOUT_SYNC_ACK` under the
  same id; `StandaloneFoodLog.acknowledge(syncID:)` then removes it, so an
  export never counts a meal LIFT for iPhone already has. Nothing is removed
  for having been *sent*: until the phone says it has the food, this watch may
  hold the only copy. A food from the bundled library never goes to the phone
  (there is no reference id it could resolve) and stays until exported.

## The LIFT Face

An Apple Watch app cannot be a watch face, so the LIFT Face is two things: the
watch app's first screen (a vertical page above Start Workout), and the
`LiftWatchWidgets` complications on Apple's own faces. Both read the same
`FaceState`.

- **Day mode by default, workout mode while a session runs.** The day is
  `1,420 / 2,300 kcal`, the macros on one line (`P 98/160  C 142/167  F 44/49`),
  an "as of h:mm" label when the phone's total is more than two hours old, and
  steps. Over a goal is red and reads the same without the red. No goal gives
  `1,420 kcal` and totals only; nothing logged gives `0 of 2,300 kcal`.
  Workout mode is the exercise title ("Bench Press · set 3 of 4", or
  "Freestyle · set N", N = completed sets + 1), the prescription, and the rest
  as a timer drawn from its end time.
- **Data.** The phone adds `dayGoals` (only while a goal is set) and `dayTotals`
  to the application context. The watch keeps a seven-day **ledger** of what it
  logged itself (`DayLedger`, in the App Group); an acknowledgement marks an
  entry as counted by the phone and never deletes it. The face total is the
  phone's total plus ledger entries it has not counted. The phone pushes the
  context, then sends the acknowledgement, under one `Date` stamp, so a total
  never arrives after the acknowledgement that depends on it.
- **The App Group** is `group.com.dugcanlift.watch`: the ledger, the phone's
  latest totals and goals, the workout snapshot and the steps cache. It is the
  watch's own and is never shared with the phone.
- **Complications.** `LiftToday` (`accessoryRectangular`) and `LiftSteps`
  (`accessoryCircular`, `accessoryCorner`). A complication cannot tick, so
  `FaceTimeline` hands WidgetKit every moment the face changes by itself
  (a rest ending, the total going stale, midnight) and the watch app reloads
  both kinds whenever its inputs change and when it becomes active.
- **Links.** A tap is `liftwatch://log` (the food log) or `liftwatch://workout`
  (the live workout). watchOS needs no URL scheme registered for `widgetURL`,
  and `simctl openurl` therefore fails; tap the complication instead. A link is
  only a request: `WatchLinkAction` ignores it during a recording or a lift.
- **Steps** come from `HKStatisticsQuery` (`StepsQuery`, in both targets) and
  are never a confident zero (`StepsResolver`): not asked is "Steps: allow in
  LIFT", a button on the app's face that raises the Health sheet. The
  complication only reads and never asks.
- **Debug launch variables** (DEBUG builds only): `LIFT_DAY_FEED` (a JSON
  dictionary fed to the day feed as an application context) and
  `LIFT_FACE_STEPS` (a step count, standing in for HealthKit, which a simulator
  has no data for). Pass them as `SIMCTL_CHILD_<name>=...` to `simctl launch`.
- **Words.** Every face string is in `FaceWords` and the Spanish catalogs of the
  app and the extension (each entry "Needs Review"); `FaceWordsCatalogTests`
  checks both.

## Device testing

The watch has no link of its own to the Mac: installs ride the paired iPhone's
connection, so when an install fails, **check the phone first** (plugged in,
unlocked, trusted). `devicectl`'s "available (paired)" does not mean
unreachable; `xcrun xctrace list devices` is the more reliable view, and Xcode's
Devices and Simulators window shows the real error when `devicectl` will not.
The watch has two ids: `devicectl` wants the CoreDevice UUID, `xcodebuild`'s
`-destination` the hardware UDID.

What only hardware can show:

1. **`transferUserInfo`, both ways.** Push a routine from Routines with the watch
   app closed, then open it: the plan should be there. Log a food on the watch
   with LIFT for iPhone not running, then open it: the food should be in today's
   log, and gone from the watch's Export Foods.
2. **The HealthKit prompt** for the new bundle id, and a heart rate during a
   lifting session.
3. **The LIFT Face on a real watch** (nothing in this repo has run on one):
   which slots Infograph Modular and the other faces accept for the circular
   and corner families, text truncation at 41, 45 and 49 mm, tinted faces and
   whether the over-goal red survives them, the complication refresh budget
   (a rest ending on a face while the app is closed), `transferUserInfo`
   acknowledgement ordering, and the Health sheet for steps. The simulator
   showed the lines, the rest countdown with the app closed, the tap targets and
   the count path; it has no step data and delivers no `transferUserInfo`.
4. Launching can be refused while the watch is on its charger or wrist-down
   ("Navigation away from clock is not allowed"); open LIFT from the app list.
