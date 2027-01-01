# Lift — iOS

Native SwiftUI rewrite of the Lift wellness PWA. Workout and food tracking,
serverless, all user data on device.

## Build commands

```bash
make doctor     # verify tooling
make foods      # fetch the barcode database (build, test and run do it for you)
make project    # regenerate Lift.xcodeproj from project.yml
make build      # build for simulator
make test       # run unit tests
make run        # build, install, launch
make logs       # tail app logs
```

Never edit `Lift.xcodeproj` — it is generated and gitignored. To change targets,
entitlements, Info.plist keys or capabilities, edit `project.yml` and run
`make project`.

**The app bundles a 47 MB database that is not in git** (see "Barcodes"):
`make foods` fetches it, and a build from Xcode's own Run button needs it run
once. Without it the build fails.

## Architecture

- **`Sources/Shared/`** — SwiftData models and store config. Compiled into BOTH
  the app and widget targets. Anything added here must not import GRDB or any
  app-only dependency.
- **`Sources/App/`** — SwiftUI views, view models, HealthKit, notifications.
  GRDB access to the bundled reference database now lives in `LiftKit`'s
  `LiftReference` product (see "Shared code lives in LiftKit" below), not a
  local `Sources/Reference/` — that directory no longer exists here.
- **`Sources/Widgets/`** — WidgetKit extension and Live Activities.
- **`Sources/ShareExtension/`** — the `LiftShare` share extension (see "A
  coach's plan link, and why Universal Links are not the answer" below, and
  "LIFT makes no network calls" for how a recipe arrives from Safari).
- **`Watch/`** — LIFT for Apple Watch, this app's companion: the `LiftWatch`
  target (`Watch/LiftWatch`), its `LiftWatchKit` package, and the sync
  contracts (`Watch/contracts`). See "The Apple Watch app" below and
  `Watch/README.md`.

The SwiftData store lives in the App Group container
(`group.com.dugcanlift.lift`) so the widget extension can read it. Do not move it
to the app's private container.

## A coach's plan link, and why Universal Links are not the answer

A coach sends a plan as a link. `Config/Lift.entitlements` declares
`com.apple.developer.associated-domains: applinks:www.dugcanlift.com` and it
stays there for the day this is signed by a paid team -- but **a free Apple
Personal Team cannot sign Associated Domains at all**, which is why
`make device-build` swaps in `Config/Lift-free.entitlements`, and
dugcanlift.com serves no apple-app-site-association file. On Doug's own phone
a plan link therefore opens the browser, and nothing reaches the app.

Coach iOS hit this wall first and answered it with three doors that need no
entitlement. LIFT now has the same three, and they all ask **`PlanLinkIntake`**,
so a link that opens one way opens every way and one that fails, fails alike:

1. **`dugcanliftlift://plan#1z...`**, a custom URL scheme (`CFBundleURLTypes` in
   project.yml, `LiftApp.onOpenURL`). Exactly that spelling: not
   `dugcanliftcoach`, which is Coach iOS's, because a scheme claimed by two
   apps on one phone goes to whichever iOS picks.
2. **Paste a Plan Link** (`PastePlanLinkView`), in Settings under Coach -- the
   section that already holds the coach's email and Send to Coach. It is a
   push, not a sheet: Settings is itself a sheet, and a second `.sheet` on
   `CoachSection` opened the screen and closed both again.
3. **The share extension** (`LiftShare`, `Sources/ShareExtension/`). "LIFT"
   appears in the share sheet for a URL or text, or a web page in Safari (where
   a page with no plan link may offer its recipe instead); it says what the plan is
   ("Plan from Doug · 1 workout · 1 scheduled day") or why it will not take it,
   and on Add queues the *fragment* in the existing App Group
   `group.com.dugcanlift.lift` (`PendingPlanLinks`). `LiftApp` drains the queue
   whenever the scene becomes active.

`LiftApp.onOpenURL` still handles the Universal Link unchanged, so the day
there is a paid team nothing has to be rewritten.

**Accepting a plan is still only `PlanPreviewView`.** No door imports
anything; each one ends at the same preview and the same `PlanImporter`.
The extension in particular **does not open the app and does not write
SwiftData** -- iOS gives a share extension no supported way to open its
containing app, and a routine appearing in someone's library from a share
sheet is not a decision the share sheet gets to make. It compiles only
`PlanLinkExtractor.swift`, `PlanLinkIntake.swift`, `RoadPickLink.swift`,
`PendingPlanLinks.swift`, `PendingRecipeImports.swift` and `RecipePageShare.swift`
from `Sources/Shared`, listed file by file, and links `LiftCore` only: never
SwiftData models, never `LiftReference`. The recipe path is decided before the
lifter-id gate, because a recipe needs no id; a plan link always wins over a
recipe. It has its own
`PrivacyInfo.xcprivacy`, because an extension is its own bundle. It is a new
bundle id, `com.dugcanlift.lift.share`, so the next free-team device build
registers one more App ID (ten per seven days is the cap).

**`PlanLinkExtractor` is the one rule for finding a plan link in text**, and it
is a deliberate port of Coach iOS's `ShareLinkExtractor` -- **change one, change
both.** The first `www.dugcanlift.com/lift/#1z...`/`#1u...` (or
`dugcanliftlift:` URL) anywhere in the text wins, whatever surrounds it;
otherwise the whole text may be a bare fragment. Another site's URL carrying a
`#1z...` fragment is refused, and so is the lifter's own `/coach/#1z...` log
link, which travels the other way and gets its own sentence rather than "not a
link". It is not in LiftKit because moving it there is a kit tag plus a pinned
bump in two shipped apps, and Coach's copy is compiled into a shipped share
extension; a third app needing the rule is when to pay that cost.

**The lifter's id is mirrored into the App Group.** An extension has its own
`UserDefaults.standard` and cannot read `coachLifterID`, which
`PlanLinkCodec.decode` needs before it will return a payload at all.
`LiftApp.init` writes it to the group suite once. Before LIFT has ever been
opened there is nothing to mirror, and the extension says so rather than
queueing a plan it could not check.

**Safari shares the address without the plan**: `lift/app.js` strips the
fragment with `history.replaceState` as soon as it has read it, exactly as the
Coach web app does, so sharing from Safari after the page loaded sends
`https://www.dugcanlift.com/lift/`. `isLiftPageWithoutPlan` recognises that and
says to share from the message it arrived in instead. Safari may pass only the
page, with no URL of its own, so `RecipeShareDecision.useLinkFlow` carries the
page's address to the link flow beside the shared text, and
`PlanLinkExtractor.isLink` is the one predicate both the decision and its tests
use.

## Conventions that matter

**Snapshot reference data on write.** `FoodEntry` and `ExerciseEntry` copy the
name and nutrition values at log time rather than storing only a foreign key
into the reference database. Reference data changes between app releases; user
history must not. Never resolve display values by joining to `reference.db` at
read time.

**Weights are always kilograms.** Every stored weight is metric. `WeightUnit`
handles display conversion at the view layer only. Never persist pounds.

The one exception is the rack, and it is not a weight anyone lifted.
`PlateSetup` (Settings › Training › Plates and bars) keeps a 45 lb plate as 45
under `plateSetup.pounds` and a 20 kg plate as 20 under `plateSetup.kilograms`:
those are the sizes stamped on the equipment, one rack per unit, never mixed
and never converted. Stored as kilograms a 45 would come back as 44.9999 and
miss its own pair. A set's weight is still kilograms, and `PlateLine` converts
it for display before asking which plates make it.

## Live sessions

**A live session is the "training now" overlay** (`WorkoutDay.liveStartedAt`
set, `liveEndedAt` nil). Three things follow it, and nothing else does:

- **The screen stays on** (`LiveSessionScreen`, attached once at the root so it
  holds on every tab). A session nobody ended stops holding after eight hours,
  as long as iOS keeps a Live Activity, and the modifier *waits* for that
  moment: a screen held awake never changes scene phase, so nothing else
  would ask again.
- **Each set gets a done tick**, which is the set's own `completedAt` (already
  in backups). Ticking starts a rest of `WatchPlanSettings` "Rest between
  sets", the watch's own setting, so the two never disagree.
- **The rest is `RestTimer`**: one at a time; the next tick restarts it;
  unticking or deleting the set that started it takes it back; End ends it.
  Kept in `UserDefaults` so iOS ending LIFT mid-rest loses nothing. Its outlets
  are a local notification at the end (scheduled on the main actor after
  permission is answered, and only if that rest is still the one wanted) and a
  Live Activity (`Sources/Widgets/RestActivityWidget.swift`, state
  `RestCountdown` in `Sources/Shared`). The activity is only ever started and
  updated by the app, with no push token.

**What the app cannot do: end a finished rest's activity while suspended.**
Past its end the activity is stale and reads "Rest over", and it goes the next
time LIFT is opened or the session is ended. Ending it from the device without
the app running would take a push, and LIFT has no server.

**Set `dayKey` whenever you set a date.** Day-scoped queries use the normalised
string key, not date-range predicates. The two must stay consistent.

**HealthKit writes must be idempotent.** Check `healthKitUUID` before writing;
set it after. Background sync retries, and duplicated Health entries are very
visible to users.

**LIFT makes no network calls**, except the one street-map download described
below. Nothing else in the app, its share extension, its widget or its watch
app requests anything from any server — the in-house rule
(LIFT superproject, `2026-10-06-in-house-runtime-design.md`), enforced by
`NoNetworkTests`, which fails `make test` on `URLSession`, `URLRequest`,
`NWConnection`, `import Network`, `import MapKit`, `import WebKit` or
`AsyncImage(` in any Swift file under `Sources/`, `Watch/LiftWatch` or
`Watch/LiftWatchKit/Sources` (the watch is outside `Sources/`, and the phone
compiles `LiftSync` from there too), and on `fetch(`, `XMLHttpRequest`,
`WebSocket`, `sendBeacon` or `import(` in any JavaScript file there
(`RecipePage.js`). WatchConnectivity is the phone and watch talking to each
other, and HealthKit is the OS's own local store; neither is a request to a
server. A target added outside those folders must be added to
`NoNetworkTests.shippedRoots`. A recipe on the web arrives **from Safari**:
the share extension's `RecipePage.js` hands over the page's JSON-LD, the
extension queues the raw block (`PendingRecipeImports`), and `RecipeImportView`
re-reads it with `LiftCore.RecipeJSONLD` for review. LIFT never fetches the
page.

**The app holds no exception to that rule; the kit holds exactly one**: the
download a person starts in Settings › Maps (`LiftMapCore`'s `MapDownload`, only
to `tiles.openfreemap.org`, never while a map is viewed). That request carries
the tile coordinates of the area the person picked -- for "Download streets
around here" an approximate location, at the scale of kilometers -- and their IP
address, to OpenFreeMap; nothing goes to the developer. Street maps (`RouteMap`
on the recording screen, the run review and Train's "Last route"; `MapsSection`
in Settings) come from `LiftKit` 1.18.1's `LiftMap` and
`LiftMapCore` products, which only the `Lift` target links -- never
`LiftWidgets`, `LiftShare` or `LiftWatch` (`MapTargetsTests` reads `project.yml`
and fails if one does). `LiftApp.init` calls `MapNetworkGuard.install()`, so
MapLibre's own session refuses every request. A map draws from the areas the
person downloaded, or the plain line (`RouteCanvas`) where none covers the run.
`NoNetworkTests` is unchanged and still scans every Swift file under `Sources/`:
this repo gains no network API, and the day it needs one the answer is the kit,
not a new exception here. The Maps section's "around here" offer asks
`OneLocationFix` for one position and **never prompts**: without location
permission the row is not shown. The licenses the maps carry (MapLibre's BSD
2-Clause, Noto's OFL, OpenStreetMap / OpenFreeMap) are `Resources/MapLicenses.txt`,
shown from Settings › Data sources › Map licenses.

**A shared recipe opens through `RecipeReviewQueue`, one at a time.** A recipe
drained from the App Group is gone from disk, and SwiftUI shows one
presentation at a time on a view and silently drops a second: presenting a
review beside `LiftApp`'s plan sheet or refusal alert could strand it, with
nothing left to retry from. So the queue holds the rules, as a value type with
no view in it for the reason `PlanLinkIntake` is one. One review at a time. A
review waits for the plan sheet and the refusal alert, and Command-comma does
not open Settings while `LiftApp` has a review, a plan or a refusal up. A
review whose sheet never appeared (`markAppeared` never came) was dropped, and
is retried on the next activation as a new item, so the sheet sees something
new to present. A plan or refusal
arriving mid-review is held, and every held one is shown in order, before the
next recipe. The same recipe queued twice is one review. The sheet closes only
by Cancel or Save -- no swipe. `RecipeReviewQueueTests` pins the queue's rules,
and the queue is Coach iOS's, kept in step with it. Do not simplify back to
binding the sheet to the first waiting item: that is the version that loses a
recipe whenever anything else is on screen.

**The loss window is accepted, and it is this one.** The App Group queue is
emptied when it is drained, not when a review is saved, so Cancel, or the app
being killed mid-review, means sharing the page from Safari again -- the step
the lifter took the first time. Accepted, not an oversight to work around.

**A recipe also arrives from a bookmark**, for the browsers Safari's share
sheet does not reach (Chrome on iPhone). The "Send to LIFT" bookmarklet reads
the page's JSON-LD in the browser and opens `dugcanliftlift://recipe#r1...`;
the contract, the wire format and the rules every build follows are
dugcanlift-kit's `bookmarklet/README.md`. `RecipeLink` is a port of the kit's
`recipe-link.mjs`, refusal for refusal, and decodes to the same
`SharedRecipePage` Safari produces. `IncomingLink` sends the `recipe` host to
it and every other `dugcanliftlift://` URL to `PlanLinkIntake` as before, so a
plan and a recipe are never read as each other. The recipe joins the App Group
queue a Safari share fills (`RecipeIntake.received`) and opens the same
`RecipeImportView`, one at a time. Cook's "Send recipes from your browser"
shows the kit's `liftApp` string. Its words, and the two refusals ("That recipe
link could not be read, so nothing was added. ..." and "That page has no recipe
LIFT can read. ..."), are the wording shared by every build: change them in all
or in none. `Resources/bookmarklets.json` and `bookmarklets.sha256` are
copied from the kit together and `BookmarkletTests` hashes what the bundle
holds, as `RoadFoodDataTests` does; `Tests/Fixtures/recipe-link*.{txt,json}`
are the kit's fixture pair. Never edit or regenerate any of them here.

**A pasted recipe is edited, not reviewed.** `RecipeImportView` can review
because a page's JSON-LD is labelled — the publisher said which strings are
ingredients. A caption is prose, so `LiftCore.CaptionRecipe` only *proposes* a
split and `RecipePasteImportView` is an editor. Keep it that way, and do not
make the parser infer past what the text states: its title rule (the first line
or none) and its yield rule (a line must open with a yield word and carry a
number) are both pinned in the kit, and the looser versions silently removed a
real line or halved every macro in a dish. Social video is out of reach by
design — no site among TikTok, Instagram, Reels or YouTube publishes a
schema.org `Recipe` — so pasting the caption is the supported path, not a gap
to close: LIFT never fetches a page.

**Dough is a calculator that ends in an ordinary recipe.** Cook's fourth
segment. The maths, the style table, the rounding and every word on the table
and in Share are LiftKit's `DoughFormula` / `DoughStyles` (1.19.0), which all six
Cook builds print; `Tests/Fixtures/dough-cases.json` and its `.sha256` are the
kit's `data/` pair, copied together and never regenerated here. Which input
changes which is `DoughCalculator` (`Sources/Shared/`, no view): a style resets
pieces, weight, diameter and percentages and keeps yeast and fermentation; a new
yeast or fermentation keeps edited water, salt, oil and sugar and puts the yeast
back to the style's; a blank, junk or negative percentage is 0; a typed weight
clears the diameter. State is in memory only. **Save as recipe is
`DoughSave`**: the kit's title and lines, each line through
`IngredientParser.parse` as the editor reads one, servings = pieces,
`totalWeightGrams` = `T`, no nutrition; then the editor opens on it.

**`recipeWeightUnit` is "g" or "oz", default "g"**, `DoughUnit`'s raw values.
It is the recipe editor's "Weigh in" and the Dough piece weight's unit, kept
apart from `servingUnit`, which is how food is logged. Both fields hold grams
and **convert through grams on a switch, never relabel** (`RecipeWeightField`):
the grams are held, not re-read from rounded text, so grams to ounces to grams
is exact and an untouched weight saves unchanged.

**Recipe search, Share and Print.** `RecipeSearch` is LIFT web's rule: title or
any raw ingredient line, lowercased substring, nothing stored, cleared with the
section. Each recipe card's menu (and long press) has Share and Print, both
from the kit's `RecipeText`, as Dough's are from `DoughFormula.text`. Print is
`TextPrinting`: `UIPrintInteractionController` with a
`UISimpleTextPrintFormatter`, no PDF code and no file; `TextPrintingTests` lays
a long recipe out on Letter and checks every line lands once. Neither is a send.

**The shopping list you can write on.** The plan's lines are still derived and
never stored; beside them sit the person's own: `AddedShoppingItem` (typed,
scanned, or from a recipe) and `ShoppingNote` (a note on a derived line, keyed
by the kit's `ShoppingListLine.key` exactly as its tick is). Both are LIFT's own
`@Model`s in **schema V12** (`v11ToV12`, lightweight: two new entities, nothing
frozen); `testAStoreWrittenBeforeV12OpensWithEveryRow` opens an on-disk V11
store under V12, and `testNoTwoEntitiesShareAName` pins the simple-name rule.
The rules are `ShoppingRows` (`Sources/Shared/`, no view): one order for both
kinds, by lower-cased name, the derived line first on a tie, then added lines by
`addedAt`; an added line's tick is `added:<lowercase id>` in the same
`ShoppingListCheck` table, so it never ticks a derived "Spinach"; a derived
line's note is not shown while the plan does not make the line, and is never
deleted for it. Every write is `ShoppingListEdits` (`Sources/App/`), which the
tests call too. An added line is text and nothing else: no amount is parsed out
of it, it has no nutrition, and it never reaches a plan, a total or Send to
Coach (`testPlanLinkByteIdenticalWithNotesAndItems`).

**Clear ticks** unticks every line and deletes the ticked added lines, and says
so under the button. An added line is removed by a swipe, its long-press menu,
or the Remove accessibility action, with Undo. The swipe is hand-built
(`SwipeToRemove`) because the list is a grid of cards in a `ScrollView` and
`.swipeActions` exists only on a `List`. **Add ingredients to the list** is on
each recipe card's menu: a stepper from the recipe's servings (0.5 a step, 0.5
at least), one line per line of the kit's `ShoppingList.build(recipe:servings:)`
worded by `addedItemText`, so it says what a meal planned at those servings
would; no meal is booked, and adding twice adds twice. **Scan** sits beside Add
where food search would offer one, and asks `BarcodeLookup`, the same lookup
food search uses, bundled USDA products included: a hit is "{name}, {brand}", a
miss says "Not in the offline food list. Type it instead." and adds nothing.
**Share and Print** send
`ShoppingRows.text`, the kit's `ShoppingListText`, grouped by aisle when "Group
by aisle" is on (see "Aisles" below), the screen's rows in the screen's order;
`Tests/Fixtures/shopping-text-cases.json` and its `.sha256` are the kit's pair.
Every word the list says is in `ShoppingWords` and is shared by the six Cook
builds: change it in all or in none.

**The store cuts the count sentinel.** `IngredientParser.countUnit` is
"\u{0000}count", and SwiftData stores a string only up to its NUL: an
ingredient read back from the store has the unit "". Since LiftKit 1.20.0 the
kit reads "" as the count itself (`IngredientParser.isCount`), in
`ShoppingList.build`, the amount labels and an ingredient's own line, so this
app's old `ShoppingRows.repaired` is gone. `testACountReadBackFromTheStoreIsStillACount`
stays, and now pins the kit alone. **Unparsed text that repeats a line's name
reads once** (kit 1.19.1): a bare "olive oil" under "1 tbsp olive oil" reads
"olive oil, 1 tbsp", in the list's text and in Add ingredients both.

**Each planned day shows its totals.** Under each day's heading in Cook → Plan,
two lines in the secondary style, from LiftKit's `PlanDayTotals.lines` (LIFT
superproject `docs/superpowers/specs/2026-11-30-plan-day-totals-design.md`):
"1640 of 1748 kcal" and "Protein 120 of 160 g · Carbs 150 of 167 g · Fat 55 of
49 g", or the totals alone with no goal, and " · from 3 of 4 meals" when some
of the day's meals have no nutrition, which are never counted as zero. A day
with no meal that has nutrition shows nothing. Each meal's figure is its own
`scaledNutrition` -- the snapshot, by servings or per gram, exactly what Log it
writes -- never the recipe as edited since. The goal is the `goalCalories` /
`goalProtein` / `goalCarbs` / `goalFat` app storage, and only when `goalIsSet`:
a placeholder is never shown as a goal. What goes in is `PlanDayLines`
(`Sources/App/`, no view); the words, the rounding (once, last, half away from
zero, ungrouped) and the all-zero "macros not set" rule are the kit's, shared
by all six Cook builds, so change them there. No color, no bar, no warning:
the text says the numbers and the person judges. The lines wrap and never
truncate. Nothing is stored and the link to a coach is unchanged.
`Tests/Fixtures/plan-day-totals-cases.json` and its `.sha256` are the kit's
pair, pinned by `PlanDayTotalsTests`.

**In a backup** they are `data.shoppingItems` (`{id, text, note?, addedAt}`, id
in lower case, `addedAt` epoch ms) and `data.shoppingNotes` (`{key, text}`),
each left out when empty and never carrying `clientId`, which is Coach's. A
restore merges an item by id and a note by key, what the phone already holds
winning, and never deletes; junk rows are skipped, and a missing `addedAt` is the
restore's time (`ShoppingBackup`, `restoreShopping`). Ticks stay out, as before.
Both keys are in `droppedHeldSections`, so a copy a pre-V12 build held as
foreign data is never written back in place of the list.

**A shared route is opt-in and trimmed.** Send to Coach always carries runs,
walks and hikes as times, distances and bests (`o`, `ob`), but the newest
one's route (`lr`) goes only when `coachShareLastRoute` is on, and it is off by
default. Even then the first and last 200 m are cut: a route usually starts and
ends at someone's front door, and a link sits in a coach's inbox indefinitely.
`CoachShare` only maps `OutdoorActivity` in — what is sent, the rounding, the
trim, the thinning and the polyline all live in LiftKit's `OutdoorShare`, and
`Tests/Fixtures/outdoor-share-*.json` were written by LIFT web. Copy them from
there; never regenerate them from this encoder, or they stop proving anything.

**Routes are drawn without a map.** The recording screen, the review screen and
Train's Last route card all use LiftKit's `RouteCanvas` -- a port of Coach web's
canvas and LIFT Android's `RoutePolylineCanvas`: the line, a dot where it began
and one where it ends, on `Theme.background`, and "Waiting for GPS…" under two
points. There is no map behind it, so no tile server learns where the lifter
runs. Do not bring MapKit back for a nicer backdrop; the distance and time beside
each card carry the facts.

**A recording ends on Cancel or Finish, never on `onDisappear`.** Under the
paged-`TabView` shell (until f0968df, 2026-10-08), switching light and dark
mid-run (a phone on Auto does it at sunset) rebuilt the recording screen with
fresh `@State`: its `onDisappear` stopped the tracker, the new view's
`onAppear` started an empty one, and the run was gone. Current main no longer
rebuilds the screen on that switch, but nothing promises it never will. So the
recording -- tracker, start time, lifecycle -- is an `OutdoorRecording` held by
the presenter (`OutdoorDaySection`) and handed to the cover as its item, and
`RecordingLifecycle` decides what an event means: the first appear starts,
disappear and any later appear do nothing, Cancel / Finish / the cover's
`onDismiss` stop. Never start or stop location from a view's lifecycle alone.
**This relies on `OutdoorDaySection` keeping its identity while a recording is
presented**: never `.id(date)` it, never put it behind an `if` or `switch`, and
never a shell that destroys tabs -- a new `OutdoorDaySection` is a new `@State`,
and the run goes with the old one.

**Light and dark both exist, and System is the default.** `Theme`'s tokens
resolve per interface style (LiftKit 1.7.0). Apply `.liftAppearance()` — never
`.preferredColorScheme(.dark)` — on the root and on every sheet, since a sheet is
its own presentation. Draw cards with `LiftCard` or `.liftCardBackground()`, not
`.background(Theme.surface, ...)`, which leaves off the hairline light cards
need. Widgets follow the phone's appearance, not this setting: iOS does not let
an app choose a widget's colour scheme.

**Large screens are laid out by width, never by device.** LIFT runs on iPad
(`TARGETED_DEVICE_FAMILY` 1,2, all four iPad orientations so multitasking
works). `RootView` measures the window: from 1024pt the tabs become a sidebar,
and every tab reads `\.pageWidth` to choose its columns through
`AdaptiveLayout` (two card columns from 640pt of content, Train's two halves
from 800pt, Cook's plan as seven day columns from 1000pt, forms and lists
capped at 700pt, everything at 1600pt). An iPad window at phone width is the
phone. Below every threshold the helpers are the plain leading `VStack` the
phone always had, so portrait iPhone must not change: compare screenshots
against main before merging a layout change. `AdaptiveColumns`/`AdaptiveGrid`
switch layouts through `AnyLayout`, not `if`, so crossing a breakpoint keeps
view state. The top bar and sidebar use `clearOfWindowControls`, or iPadOS 26's
window buttons sit on top of the Home tab.

**Saturated fat, sugar and sodium are tracked, never targeted.** No goal, no
bar, nothing "over". nil means the source did not say — never zero — so a
day's total covers only the foods that recorded each value and says so when
that is not all of them ("from 3 of 5 foods"). Display rounding, `fx`/`fe` in
Send to Coach and `ux` from a plan all go through LiftKit's `ShareNutrients`,
so the phone and the coach read the same number. The rules are
`NutrientDetailsDisplay`, `FoodEntryEdit` and `RecipeMacroEntry`, not views.

**A set may record a side, and absent is "both" forever.** `SetEntry.sideRaw`
is schema V8 (`LiftPreSideShapes` freezes what V6 and V7 shipped, and
`Tests/Fixtures/v7-simulator.store` is a store the V7 binary wrote). Nothing is
backfilled: every set logged before this is two-sided, which is honest, and no
decoder anywhere should guess a side from an exercise name. Whether a lift is
logged per limb is the lifter's choice, kept in `perSideExercises` keyed
`name|equipment` — `UnilateralGuess` only pre-ticks the box, and a "no" on a
name it says yes to must stick. **Its terms are matched as whole words**, over
a name with everything that is not a letter or a digit turned into a space:
one list, shared term for term with LIFT web's `UNILATERAL_TERMS`
(`lift/sides.js`), LIFT for Android's `PerSideLogging` and Coach iPhone's
`UnilateralGuess`, so change a term in all four or in none. It was a substring
match until 2026-09, which pre-ticked a cold plunge for "lunge" — every
singular and plural is listed rather than matched by prefix, and the "-ed"
spellings too ("One-Legged Deadlift"), precisely because whole words cannot
see a shorter term inside a longer word. No bundled exercise name reads
differently either way; the names this gets wrong are the ones a coach types
into a plan.

**A lift's identity is name, equipment *and* side** wherever sets are grouped
or charted (`LiftKey`), for the same reason equipment joined it: a left-arm row
and a right-arm row are not the same lift. A two-sided lift is untouched — one
series, no imbalance figure. The maths is `LiftProgression`, a value type with
no view in it and unit tests, because a rule in a view's `@State` cannot be
tested and this one decides what someone is told about their own body.
**Tracked and shown, never targeted**, exactly as saturated fat, sugar and
sodium are: no threshold, no colour, no prompt to fix anything.

**On the wire, side is bits 1-2 of the share tuple's `flags`** (0 both, 1 left,
2 right) and a named `side` field in a backup, omitted when both. Bits in the
link so the tuple stays six fields and an older decoder still reads the weight
and the reps; a name in the backup because that file is read by people and by
three platforms. The documents in the `dugcanlift-coach` repo are the contract;
`PerLimbTests` pins this side of it.

**A coach's plan can carry sides** (PLAN-FORMAT.md "Sides"): `b: 1` on an
exercise done each side, and a sixth set-tuple position naming a side, read
masked through LiftKit's `PlanSetFlags`. Accepting an each-side exercise turns
per-side logging on for that lift. Starting it keeps the prescription with the
logged exercise: the header counts against it (`L 0/3 · R 0/3`, `L 4/3` when
over, never capped), Add set lands on the side the next unfilled prescribed set
names and takes its numbers, and sided sets are logged as they are done rather
than pre-filled; two-sided sets are copied in as before. A named set on a lift
not logged per side shows L / R until it is logged, without touching
`perSideExercises`. Progression, imbalance and volume read the log, never the
plan. The rules are `Prescription` (a port of LIFT web's `sides.js`).
**Where it is kept: `PlanSides`, a `UserDefaults` side-car**, keyed by the
routine's exercise and set ids and by the logged `ExerciseEntry` id -- not
properties on LiftKit's shared routine `@Model`s, which would mean freezing
`Routine`, `RoutineExercise` and `RoutinePrescribedSet` in every schema version
since V3, and not a V9 on `ExerciseEntry` for a suggestion. It is not in the
backup file: a restored session loses only its targets, never a set.
`PlanSidesDegradationTests` pins how a build without any of this reads such a
plan (as two-sided sets, weights intact) against Coach web's fixture
`Tests/Fixtures/web-plan-per-side.txt`; never regenerate it from Swift.
**The watch carries them too**: `WatchPlanBuilder` reads `PlanSides` and fills
`eachSide` / `side` on the watch's own contract, and `GuidedSession` counts and
alternates by the same rules (see "The Apple Watch app" below).

**A coach's plan can carry set types** (PLAN-FORMAT.md "Set types"; the LIFT
superproject's `2026-10-28-set-types-design.md`): `g`, a positive integer on
adjacent exercises done round by round (two a superset, three or more a
circuit), and bits 3-4 of a set tuple's sixth position, `1` drop and `2`
rest-pause. **`g` is read app-side** by `PlanGroupLink`, off the same fragment,
for the reason `rf` is -- `PlanWorkoutExercise` is LiftKit's and has no `g` --
and rides in `PlanLinkIntake.IncomingPlan.exerciseGroups`; it is in
`PlanImporter.hash` and an ungrouped plan writes no key, so it hashes as before.
The kind needs no reader: `SetKind(planTuple:)` masks the tuple `PlanPayload`
already decodes, and `PlanSetFlags.sideBits` still reads a left drop set (10) as
left. **Only a JSON positive integer is a group, adjacency makes the group, a
group of one is none, and an exercise's first set is always straight**
(`SetKind.at`). The rules are `ExerciseGrouping`, Coach web's `prescriptions.js`
and Coach iPhone's `PrescriptionTypes.swift` rule for rule: storage is
renumbered 1, 2, 3; "Superset with next" joining onto a group takes the whole
group, splitting keeps what is before the split; labels "Superset A" / "Circuit
A" with members A1, A2; a set reads side then kind ("30 x 12 L drop").

**Kept in `RoutineSetTypes`, a `UserDefaults` side-car** like `PlanSides` and for
its reason: groups by `RoutineExercise.id`, kinds by `RoutinePrescribedSet.id`.
`startSession` copies them onto the day by `ExerciseEntry.id` / `SetEntry.id`,
offsetting a second routine's group numbers so two supersets started on one day
never merge into a circuit by being neighbours; a sided set, logged by Add set
rather than pre-filled, takes its kind from `CoachPrescribedSet.kind` in
`PlanSides.logged`. `RoutineRemoval` sweeps the routine's entries and leaves the
logged copies. The routine's exercises open from its name on Routines
(`RoutineDetailView`): the set types are editable there, the numbers are not --
this build has never had a routine editor for them. Under an exercise's name
there, **"set 3 drop, set 4 rest-pause"** names its kinded sets by number from
1, and says nothing when every set is straight (`SetKindLine`): LIFT Android's
`RoutineExercise.summary` line and LIFT web's `routineSetKindsLine`, word for
word. Change it in all three LIFT builds or in none. **Not in the backup**: this
build writes no `routines[]` at all (a file's `routines` section is held and
written back untouched, `group` and `kind` included), so there is nowhere for
BACKUP-FORMAT's two fields to go until it does.

**The rest follows the round** (`SessionRest`, a value type with tests; Train's
day decides, because the next set may be another exercise's). The order is
round by round across a group, skipping a member that has run out. Ticking a set
while another set of its round is not ticked starts no rest and the banner says
"Next: Seated Cable Rows"; the round's last tick starts the Settings rest.
Otherwise the next not-ticked set decides: a drop set is no rest and "Drop set
next", rest-pause is 15 seconds (fixed, not a setting). A tick with no rest ends
a rest still running. Rest turned off in Settings is still nothing at all.
`RestTimer.cue` is the no-rest line: not persisted, not on the lock screen. The
watch carries set types too (see "A coach's set types travel to the watch"
below). Nothing
here reaches a coach: SHARE-FORMAT has no set type, so a drop set goes to them as
an ordinary set. `Tests/Fixtures/web-plan-set-types.txt` is Coach web's own;
never regenerate it from Swift.

**A struct a model stores is part of the schema.** SwiftData flattens
`NutritionFacts` into one column per field on FoodEntry, Recipe, PlannedMeal
and `RememberedFood.per100g`, so a new field in LiftKit is a schema change
here, and the version that adds it must freeze `RememberedFood`'s V10 shape
alongside the others. LiftKit 1.9.0's
`saturatedFatG` needed `LiftSchemaV7` and a frozen seven-field copy; without it
every existing install failed to open its store (134504). Verify any schema
change by installing over a store the previous build wrote, not only in tests —
`Tests/Fixtures/v6-simulator.store` is one.

**A coach's sides travel to the watch as well.** `PLAN_PUSHED` carries
`eachSide` on an exercise and `side` on a prescribed set, both **omitted** when
they say nothing -- never `false`, never `"both"` -- so a plan without sides
hashes to what it always did and is not re-pushed. `WatchPlanBuilder` fills
them from `PlanSides`, `SetSide.planSide` maps this app's own side onto
`LiftSync`'s `PlanSide` (identical raw values, deliberately: one word in the
store, in a backup and on this wire), and the watch's `GuidedSession` is a port
of `Prescription`'s rules, so an each-side exercise is twice the sets and
alternates the way Add set does here.

**A coach's set types travel to the watch as well.** `PLAN_PUSHED` carries
`group` (a positive integer) on an exercise and `kind` (`"drop"` /
`"restPause"`, `SetKind`'s raw values, which `SetKind.planKind` maps onto
`LiftSync`'s `PlanSetKind`) on a prescribed set, both **omitted** when they say
nothing -- never `0`, never `"straight"` -- so a plan without them hashes as
before. `WatchPlanBuilder` fills them from `RoutineSetTypes`: groups renumbered
as runs, so a group of one is never sent, and no kind on a first set. The watch
reads both leniently (anything but a positive integer is ungrouped, an unknown
word is straight), reads a first set as straight whatever arrived, and labels
with `ExerciseGrouping`'s own words through its port, `PlanGrouping` ("Superset
A · A1", "Circuit B"). **The order and the rest are `SessionRest`'s**, ported
into `GuidedSession`: round by round across a group, skipping a member that has
run out; no rest inside a round ("Next: Seated Cable Rows" on the Now screen),
none before a drop set ("Drop set next"), 15 seconds before rest-pause. One
difference, decided: the watch's round is one *prescribed row* of each member,
so an each-side member does both its sides in its round (left, right, partner,
rest), where the phone, which logs a sided set as it is done, counts each sided
set as its own place. Nothing is graded on the wrist either.

**The watch is told what to lift, in kilograms, with blanks left blank.**
`PLAN_PUSHED` carries today's plan to the watch app: the routine a coach's
plan booked for today, or one the lifter sent by hand from Routines
(`WatchPlanPin`, a day-scoped `UserDefaults` pin rather than a field on the
shared `Routine` model). `WatchPlanBuilder` decides which; the wire types are
`LiftSync`'s (see below). Three rules carry the risk: the wire field is
`weightKg` and `RoutinePrescribedSet.targetWeightKg` is already kilograms, so
nothing on that path converts; every prescribed field is optional and a blank
travels as an absent key, never a zero or a `null`; and a re-push of an
unchanged plan keeps its revision (`WatchPlanRevisions` hashes the payload),
because the watch ignores a revision it has already seen.

**Road Food ranks against Home's number and logs an ordinary entry.** The
rules are `RoadFoodRanking`, a port of LIFT web's `lift/road-food.js` with its
tests ported alongside -- change one, change both. What is left of today is
`RemainingMacros`, which Home's headline also reads. The curated list is
`Resources/road-food.json`, copied unchanged from `dugcanlift-kit/data/`; with no
file, a DEBUG build falls back to `RoadFoodSample` (web's fake-named fixture,
inside `#if DEBUG`) and a release build hides Road Food entirely. Blank stays
blank: a missing fibre, saturated fat, sugar or sodium logs as nil, and an item
missing one of the four core macros is not logged at all, because
`NutritionFacts` would store it as zero. No location, ever.

**A meal can be put together before it is ordered** (`RoadFoodMeal`, build
plan item 3). The "+" on a row adds that item to a tray pinned to the bottom of
the screen. The tray reads "2 items · 520 kcal · 40 g protein · fits, 380 kcal
to spare" against Home's number, and "Log meal" logs each item as its own
entry, exactly as "Log it" would.
- Only items that can be logged can be added, so a total is never a partial
  sum passed off as a whole.
- The tray isn't kept: a new place is a new order.
- It needs no course field in the data. It is a LIFT-only feature, and nothing
  goes on the wire.

**Avoiding allergens is one-sided on purpose** (`RoadFoodAllergens`, build
plan item 2). The data is what each chain's own allergen chart says an item
**contains**, and a chain's `allergensCovered` is set only where the chart
says what it covers.
- An item containing something avoided is hidden and counted.
- An item the chart is silent on, or a chart that doesn't cover the allergen,
  stays on screen with "Milk not stated". A list that hid only what it knew
  about would read as safe when it isn't.
- Nothing says "safe".
- The Avoid row says the chart is the chain's own and that cross-contact isn't
  covered.
- The avoid list is `roadFoodAvoid` in `UserDefaults`, shared by every place;
  avoiding nothing removes the key.

**The copy is pinned to the kit's bytes.** `Resources/road-food.sha256` is the
kit's checksum of `road-food.json`, copied across with it, and
`RoadFoodDataTests` hashes **what the app bundle actually holds** and asserts it
matches. Everything else here checks the data's shape -- it decodes, the dates
are usable, no fake name got in -- and a copy several chains behind passes all
of it. Hashing the bundle rather than the file on disk also means a build that
quietly dropped the resource from the target fails instead of passing.

When that test fails, copy `road-food.json` *and* `road-food.sha256` from
`dugcanlift-kit/data/` over together. Never edit either file here, and never
re-write the checksum by hand to make the test pass: the kit writes it with
`node data/validate-road-food.mjs --write-checksum`, and the other four app
repos pin the same one, so a hand-written hash only moves the failure somewhere
further away. `Tests/Fixtures/road-food-sample.json` is pinned the same way
against `road-food-sample.sha256`, and is shared with LIFT web and
`dugcanlift-lift` -- and `RoadFoodSample.swift`'s inline copy is pinned against
the fixture, so those four move together or not at all.

**Two dates, and the warning keys off the chain's.** `checkedOn` is the day a
person read a chain's chart; `publishedOn` is the date the chart **states about
itself**, optional and only as precise as the document is -- `"2021-03-29"`
where Whataburger's says "as of March 29, 2021", `"2022-11"` where Burger
King's says only "NOVEMBER 2022", and absent where the document states none.
`RoadFoodRanking.ageDate` picks the first over the second and `isStale`
measures six calendar months from it, so a 2021 chart read this morning says
so: "These numbers are from the chain's chart dated Mar 29, 2021." A chain with
no document date keeps the older sentence word for word. Both dates are on
screen ("Published Nov 2022 · checked Sep 23, 2026"), because what a chain
published and when someone read it are different facts. `publishedText` never
prints a date more precisely than the document wrote it: "Nov 2022", never
"Nov 1, 2022".

**A coach's road picks arrive in the plan link and only reorder.** `rf`
(PLAN-FORMAT.md "Road picks") is a flat list of Road Food item ids. It is read
**app-side**, by `RoadPickLink`, off the same fragment `PlanLinkCodec` just
accepted -- not by a field on LiftKit's `PlanPayload`, because the kit is
pinned to an exact tag Coach iOS shares and a list of strings is not worth a
tag plus a bump in two shipped apps. `PlanLinkIntake.IncomingPlan` carries the
payload and the picks together from every door, so no screen can accept a plan
and drop its picks, and `rf` is **in `PlanImporter.hash`** or a coach resending
the same week with a different answer would have the link refused as already
imported. An empty list writes no key into the hashed mirror, so every plan
without picks hashes exactly as it did before (`PlanRoadPicksTests`).

They are stored in `RoadPicks`, a `UserDefaults` side-car like `PlanSides`, and
are **not in the backup** -- the coach still holds them. A plan carrying picks
replaces them whole; a plan with no `rf` changes nothing, because that is also
what every older Coach and every recipe-only send looks like, so **clearing is
this phone's own action** on the Road Food screen. What they do is
`RoadFoodRanking.withPicks`: a **stable partition**, picks first inside each
group. The same items fit, in the same order among themselves; a pick that is a
little over stays in that group and one more than 10% over stays hidden. An id
this build's `road-food.json` does not have is **skipped silently and not
counted**, and is kept in storage rather than filtered on arrival. Rows say
"Doug's pick" in weight, never colour: shown, never targeted, like the nutrient
lines. `RoadPicksDegradationTests` pins what a build without any of this makes
of the same link, against Coach web's own fixture
`Tests/Fixtures/web-plan-road-picks.txt`; never regenerate it from Swift.

**The shell is a paged `TabView`, so `.onDelete` never opens.** `RootView`
wraps the five tabs in `.tabViewStyle(.page(...))`, which takes every
horizontal drag for itself -- a swipe on Home turns to Food, and on Routines,
the last page, it does nothing at all. Swipe-to-delete inside any tab is
therefore unreachable, however correct the code reads. A row that can be
deleted needs a button (`RoutinesView`, `OutdoorActivityListView`) rather than
`.onDelete`, and a new `.onDelete` anywhere in this app is dead code. That
holds for a screen pushed inside a tab too, and it was measured there as well:
swiping a row of the Outdoor list, which is pushed inside Train, pages the
whole shell to Routines.

**A navigation bar does not follow a change of interface style on its own.**
`Theme`'s colours are dynamic `UIColor`s, so the whole screen re-draws when the
phone goes light or dark without SwiftUI invalidating anything -- and a body
that never re-runs never re-applies its navigation bar, which keeps the colours
it resolved when it was built. Measured on Routines: switching to light left the
title white on parchment and the "+" a dark-mode glass circle over an otherwise
light screen. `RoutinesView` reads `\.colorScheme` and hands it to
`.toolbarColorScheme(_:for: .navigationBar)`; reading it is what makes the
change invalidate the body, naming it is what the bar picks up. Routines is the
only tab root with a visible system bar -- Train hides its bar, Home, Food and
Cook sit in no stack, and every other bar is on a sheet, which is built fresh
each presentation and was measured to re-resolve on its own. Any new screen that
shows a system bar outside a sheet needs the same two lines.

**Deleting a routine is `RoutineRemoval`**, not view code -- the rule
`PlanSides` follows and Coach's `ClientRemoval` follows, because a rule in a
view's `@State` cannot be tested and this one decides what somebody loses.
**What goes:** the `Routine`, by cascade its `RoutineExercise`s and their
`RoutinePrescribedSet`s, plus the three things that name a routine as a plain
value and no cascade reaches -- every `ScheduledSession` a coach booked it on
(left behind, one draws "Coach scheduled: X" forever and does nothing when
tapped), the `WatchPlanPin` when it is this routine, and this routine's
`PlanSides.eachSide` / `.sides` entries. **What stays:** every workout already
logged from it, which is the whole point of snapshotting a name and its numbers
at log time, and `PlanSides.logged`, which is deliberately a copy rather than a
link back. It is one `save()`, so a failure rolls back whole. The confirmation
always says what stays and leaves a count of zero out entirely, the distinction
Coach's own confirmation makes.

**Deleting a recorded run is `OutdoorRemoval`**, the same kind of rule as
`RoutineRemoval` and for the same reason. **What goes:** the
`OutdoorActivity` row, and with it the route -- `RoutePoint`s are encoded into
`routePointsData` on the row itself, not a model of their own, so there is
nothing to sweep and, unlike a routine, no orphan is possible: nothing else in
the store names an activity. **What is worked out again rather than deleted:**
the personal bests, the Last route card and a coach's `o` / `ob` / `lr`, all of
which are read live from the query rather than stored, so the farthest run
simply becomes whatever is now farthest and the coach's copy catches up at the
next send. **What stays: the workout in Apple Health.** When `healthKitUUID` is
set, LIFT wrote an `HKWorkout` with its route into the person's Health store,
and deleting here does not touch it -- that data is shared with the rings and
every other app that has read it, the delete would be silent and has no undo,
`HealthKitManager` has never deleted anything, and a delete there can fail on a
revoked authorization nobody can see. The confirmation says so in words
whenever there is a workout to say it about, and says nothing about Health when
there is not. One confirmation, two ways in
(`DeleteOutdoorActivityAlert`): the list row and the review screen's own
button, which used to be an unconfirmed "Discard" that deleted a year-old run
as readily as a recording from ten seconds ago.

**A run keeps its heart rate as three figures** -- `OutdoorActivity.averageBpm`
and `maxBpm` (whole bpm) and `heartRateSource` (the strap or watch's name), all
optional, schema V11 (`v10ToV11`, lightweight). **`LiftPreRunHeartRateShapes`
freezes what V4-V10 shipped**: `OutdoorActivity` is one live class named by
every version since V4, so without the freeze the columns land in all of them
at once and SwiftData refuses to open any store (`Duplicate version checksums
detected`). `testAV10StoreOpensAsV11WithItsRunIntactAndNoHeartRate` writes an
on-disk V10 store and opens it under V11. Nothing is backfilled: a run recorded
before reads nil, which is "no figure", never zero. No per-second readings are
stored. In a backup the keys are `averageBpm`, `maxBpm` and `heartRateSource` on
each `outdoor[]` entry -- the names sets and sessions already use -- each
omitted when nil; a restore reads a non-integer, a string or a boolean as nil.
The Coach share link is unchanged: nothing about a run's heart rate goes to a
coach.

**Reload widget timelines after writes.** SwiftData does not notify the
extension. Call `WidgetCenter.shared.reloadAllTimelines()` after any mutation
that changes widget content.

## Cook: aisles, Cook mode, tags, photos

LIFT #5 (LIFT superproject, `docs/superpowers/plans/2026-11-30-recime-features.md`
and the 2026-11-12 plans 1-4 beside it). Every rule here is shared by all six
Cook builds and lives in LiftKit (1.21.0); this app holds screens and storage.
The words are the approved list in that plan's "Shared details": copy them,
never retype them.

**Aisles.** Each shopping row carries an aisle (`ShoppingRow.aisle`), derived
every time the list is built and never stored: a plan line's is the kit's
`ShoppingListLine.aisle`, an added line's is `ShoppingAisle.aisle(forAddedText:)`
on its text. A can, jar or tin unit is Canned & jarred whatever the name; no
match, or no parsed item, is Other ("Other is fine, a wrong aisle is not").
`ShoppingRows.grouped` puts rows under the ten headings in the kit's order,
empty aisles left out, each aisle keeping the list's own order, so grouping
changes no tick, amount or note. "Group by aisle" is
`@AppStorage("shoppingGroupByAisle")`, on by default, per device, never in a
backup; Share and Print pass `grouped:` to follow it. The matcher is tested in
the kit against `aisles-cases.json`; `ShoppingAisleTests` pins the list's half.

**Cook mode** (`CookModeView`, from a recipe card's menu or the editor's Cook
button): one step a page, Back and Next (Next stops at the last step), Done to
close (the word every build uses), an Ingredients sheet with a servings stepper
by 1 from the recipe's own (0 reads as 1; its buttons say "One serving fewer"
and "One serving more"), and "This recipe has no steps yet." with Edit. Paging and scaling are
the kit's `CookMode`; numbers inside a step never scale. **`ScreenHold` is the
only writer of `isIdleTimerDisabled`**: a live session and Cook mode each say
whether they want the screen, and it stays on while either does, so closing
Cook mode between sets cannot let a session's phone sleep.
`CookModeTests.testOnlyScreenHoldWritesTheIdleTimer` scans `Sources/` for a
second writer.

**Tags** are a side-car, never a field on the kit's `Recipe` (a schema change
for two shipped apps): `RecipeTagStore`, JSON `{uuidString: [tag]}` in
`UserDefaults` under `recipeTags`, no key when empty. The rules (trim, drop
blank, one tag per spelling ignoring case, first-typed case kept, chip order)
are the kit's `RecipeTags`. The editor holds tags in `@State` and writes them
on Save; its field stops at 40 characters and the rule never cuts. The chip
row (All, then most-used first) and the search box both narrow the list: a
recipe shows when it matches the text **and** the chip; a chip whose last
recipe went falls back to All. Deleting a recipe is `RecipeDeletion`, which
sweeps its tags. In a backup each recipe carries `tags`, omitted when empty,
read leniently, and a restore unions (the phone's first, then the file's not
already there) and never removes. Tags never reach a plan, a total, a
shopping line or Send to Coach.

**Import from a photo** opens the caption editor (`RecipePasteImportView`)
with the system's photo picker: up to four pictures in the order picked, read
on the device by Vision (LiftKit's `LiftPhotoText`, which only the `Lift`
target links), joined by the kit's `PhotoRecipeText.join` and put in the box
as a paste would be. `PhotoImport` holds what the box and the line under it
say. The pictures are held only while read: never stored, backed up or sent.
No camera button and no permission string; nothing is saved from a photo,
and `IngredientParser` still reads every number from the text approved.

## Cook week tools: Fill my week, Move, Add all, Duplicate

LIFT superproject, `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`
(build plan items 19, 20, 30, 31). The search, its summary and the copy name are
LiftKit's (1.22.0: `FillWeek`, `CopyName`, `Recipe.duplicated`,
`Routine.duplicated`, `ShoppingList.build(portions:)`), checked against
`Tests/Fixtures/fill-week-cases.json` and `copy-name-cases.json`, the kit's
bytes with their `.sha256`: copy both over together, never regenerate. Every
word is the spec's.

**Fill my week** (`FillWeekView`, from Cook → Plan) picks from the person's own
recipes toward their goal, on the device, greedily. `FillWeekInput` is what
goes in: a planned meal's figures are its own scaled snapshot (the figures day
totals read), the goal is `PlanDayLines.goal` (a placeholder is never aimed
at), tags come from `RecipeTagStore`, and the four meal toggles are remembered
under `fillWeekSlots` on the device, never in a backup. It is off, with one
line, without a goal or without a recipe that has macros. **It pretends to
nothing**: no "best", "optimal", "perfect", "balanced", "match" or percentage,
no color on a day, and a recipe without macros is counted and never picked,
never a zero. **The review is the gate**: `FillWeekReview` holds the picks as
values, its day lines are `PlanDayTotals.lines` over planned plus suggested
meals, and `book` -- one save, "Add N meals to the plan" -- is the only write.
Back and Cancel book nothing, and there is no undo after Add.
`FillWeekWords` holds the words and `testFillWordsNeverGrade` reads them.

**Move** (`PlanMove`): a glyph beside a planned meal's remove glyph opens
`MoveMealSheet` (Day, Meal; Move once one changes), and the same meal drags
onto any slot of the shown week (`PlannedMealDrag`, the meal's id under the
private type `com.dugcanlift.lift.planned-meal`, exported in project.yml). A
move sets `dayKey` and `plannedFor` (noon) together and the meal type, and
nothing else; a slot takes the meal beside what is there; its own slot is a
no-op; **a logged meal has no Move and does not drag**. VoiceOver hears "Moved
Turkey chili to Tuesday, dinner." Drag is never the only way.
On a phone the two glyphs sit beside the name; in the iPad's seven day
columns they get their own line under the meal (Move left, remove right),
because beside the name they left a seventh of the page a few letters a line
("Pean / ut / But- / ter").

**Add all to the list**: a collection is a tag. With a chip chosen, the
recipes shown (chip and search, `AddAllToList.shown`, which the list itself
reads) go on the list in one aggregate (`ShoppingList.build(portions:)`), each
at its own servings, as added lines that never merge. Nothing is stored and no
chip is remembered.

**Duplicate**: a recipe card's menu and long press; the copy (`RecipeDuplication`)
gets the original's tags under its own id, is saved at once, and its editor
opens. A routine's row: LIFT cannot rename a routine, so the "Duplicate routine"
sheet asks for the name first (with the folder sentence for a named folder),
then the copy opens in its detail. `RoutineDuplication` re-keys `PlanSides`
(each side, named sides) and `RoutineSetTypes` (groups, kinds) to the copy's
ids, so deleting either leaves the other's whole; nothing logged or booked is
copied, and a plain routine's copy writes no side-car at all.

## Programming: equipment, rotations, the next weight

From openGym's list (LIFT superproject,
`docs/superpowers/plans/2026-10-28-build-plan.md`). All three are this app's
own: no schema change, nothing in LiftKit, nothing on the wire.

- **My equipment** (`MyEquipment`, Settings → Training) is stored as what the
  lifter does *not* have, so an untouched phone hides nothing, and owning
  everything removes the key. An exercise with no equipment listed is never
  hidden. Search says how many it left out and offers "Show all". It searches
  deeper when filtering, or the first 30 matches could all be ones it then
  throws away. `MyEquipmentTests` fails if `exercises.db` gains an equipment
  value with no switch.
- **A folder is a rotation** (`RoutineRotation`). Up next is the routine after
  the last one started from that folder, by the `routine:<exercise id>` refs
  `startSession` writes; its order is the order routines were added, names
  breaking a tie, and Routines lists a named folder in that order. The default folder is not a rotation and stays newest first. Train offers today's
  up next only while today is empty and no coach booked it, and only from a
  rotation someone has started.
- **The next weight** (`ProgressionRule`, shown by `ProgressionHint`) is double
  progression: every working set at last session's top weight reached the
  routine's reps, as many sets as it asks for, is up one step (drop and
  rest-pause sets count on neither side, and "Use" leaves them be, so a top
  set and its drops progresses as a one-set routine); short is the
  same again; short at the same weight two sessions running backs off about
  10%. It works in the lifter's unit, so a step is a real plate pair (two of the
  smallest plate owned for a bar, otherwise 5 lb or 2.5 kg). It is a line with
  its reason and a "Use" button that fills only sets not ticked done. **None
  for a routine a coach scheduled**: the coach programmes those numbers. None
  for a lift logged a side at a time, a bodyweight lift, or a lift with no
  earlier session.

### Train tools (items 21-29)

LIFT superproject spec `docs/superpowers/specs/2026-12-02-train-from-alpha-progression-design.md`
and its plan's Phase I. The rules are LiftCore's (`WarmupRamp`, `DeloadRule`,
`PersonalBests`, `Effort`, `StarterSplitPicker`, `TapeSite`); this app owns
how its log and its gym are read into them. Each rule's `*-cases.json` and
`.sha256` in `Tests/Fixtures/` are the kit's bytes: copy both together, never
regenerate or edit them, and where the spec's examples disagree the fixtures
win.

- **Warm-ups** (`WarmupSuggestion`): "Warmups for 225 lb: 45 x 10 · 90 x 5 ·
  135 x 3 · 180 x 2" under the next weight, with Add, when an exercise has a
  working weight (its heaviest straight working set), no warm-up yet, and
  "Suggest warmups" is on. Rounded down to the current gym: its plates through
  `PlateMath` for a bar lift, its dumbbells, otherwise 5 lb / 2.5 kg steps. Not
  for a lift logged a side at a time. Add puts the sets before the first
  working set, unticked. Warm-ups stay out of the next weight, the lighter
  week, records, counts and charts, as they always have. The backup now writes
  BACKUP-FORMAT's common `isWarmup: true` (omitted when false) and still reads
  `ext.ios`.
- **Lighter week** (`LighterWeek`, `LighterWeekCard`): offered at the top of
  Train today only, with `DeloadRule`'s reason, when two or more of the
  lifter's own lifts have stalled; "Start a lighter week" (7 days), "Not now"
  (14), "End it now". The state is `deloadWeeks` / `deloadSnoozedUntil` in
  `UserDefaults`, not in the backup. During one, the next-weight line is the
  lighter week's ("Lighter week: 165 lb, 2 sets of 8. About 10% under 185
  lb."). **Never a coach's routine**: a lift started from a booked routine is
  not read, and its line is unchanged. Days inside a lighter week are not read
  by the next weight.
- **Gyms** (`Gyms`, Settings → Training → Gyms): a gym is a name, its
  equipment, its plates and bars, and its dumbbells, stored as one `gyms`
  value in `UserDefaults` and not in the backup. **The first read (at launch)
  builds "My gym" from `equipmentNotOwned` and `plateSetup.*` exactly**, and
  leaves those keys where they are. "Gym: Home" shows at the top of Train only
  with two or more. A dumbbell lift's next weight goes to the next dumbbell
  owned and backs off to one owned. A day does not record its gym.
- **New bests** (`NewBestsCard`): under a day's exercises, by name, equipment
  and side; worked out when shown and never stored. Drop and rest-pause sets
  count; warm-ups do not; a first session shows none. No badge, no streak.
- **Sort** (`ExerciseSort`, Add Exercise): Recent · Most done · A to Z in
  `exerciseSort`, by `name|equipment` -- the picker once keyed history by
  `exerciseRefID`, so a lift started from a routine (`routine:<id>`) never
  counted as recent. It sorts the whole library before the cap.
- **RIR** (`EffortSetting`, Settings → "Show effort as RIR"): every place this
  app prints effort goes through `Effort` ("@8" or "RIR 2"), and a typed RIR
  stores 10 − RIR. **Only the words change**: storage, the backup, CSV, Send
  to Coach and plan links keep RPE. Under RPE a typed 0 is still blank. The
  Apple Watch follows through the plan's optional `effort: "rir"` (see the
  watch section).
- **The routine editor** (Edit on a routine's page, `RoutineEditing`): name,
  each prescribed set's reps, weight, RPE/RIR, time and distance, Add set, a
  swipe to remove one, Remove, Add exercise (three blank sets). **Blank stays
  blank**, never 0. No Edit for a routine a coach booked (a `ScheduledSession`
  names it). **Arrange** on each folder header (`ArrangeFolderView`): drag an
  exercise within or between routines, or its menu's Move up / Move down /
  Move to; a moved exercise leaves its superset and both routines regroup; a
  coach's routine is marked "From your coach" and is neither source nor
  target. **Copy a routine in** is `Routine.duplicated(name:)`, named by the
  routine's own name when free in the folder and `CopyName.next` otherwise,
  with `RoutineSetTypes` and `PlanSides` re-keyed through its id maps.
- **Starter splits** (`StarterSplitsSection`): "Days a week" 2-6
  (`splitDays`, 3), "With your equipment at Home · Change", the fitting
  strength splits (every routine and exercise shown first) and "Add these 3
  routines", then "Mobility and runs". `Resources/splits.json` and
  `splits.sha256` are the kit's `data/` bytes.

## Progress: the year, muscles, body weight, photos

LIFT superproject `docs/superpowers/plans/2026-10-28-build-plan.md`, items
9-12. The rules are `ProgressRules.swift` and are pinned by
`ProgressRulesTests`. **Counting, never grading**: an empty week is a column
of empty squares, and "No sets yet" lists muscles with nothing said about
them.

- **Your year** (Train) shows every day of the last 53 weeks as a square.
  - The square's level comes from that day's working sets in fixed steps:
    1-9, 10-19, 20 or more. Fixed steps, not quartiles, so a day reads the same
    next month.
  - Days after today draw as nothing, never as rest days.
- **Muscles this week** (Train) counts working sets per primary muscle.
  - A muscle comes from the logged exercise first, then from `exercises.db` by
    name and equipment, then by name alone. A routine-started exercise is
    logged with no muscle, which is why the fallbacks exist.
  - An exercise that can't be placed is counted as unplaced and said in words,
    never guessed.
  - It is a list with bars, not a body drawing: a drawing needs artwork LIFT
    can license.
- **Body weight** (Home) is `BodyMeasurement` rows, the ones backups and Send to
  Coach already carry.
  - One weigh-in a day: logging again replaces today's entry.
  - The chart covers the last 90 days.
  - The goal is `bodyWeightGoalKg` in `UserDefaults`, drawn as a dashed line;
    0 means no goal.
- **Progress photos** (Home → Body weight → Photos) are files in Application
  Support/ProgressPhotos. **Never rows, never in a backup, never sent.**
  - A photo is megabytes and the store is copied whole into every backup.
  - They are picked with `PhotosPicker`, which needs no photo-library
    permission.
  - Each is re-encoded to at most 2048 px, which also drops location metadata,
    and written with complete file protection.
  - The screen says in its own words that photos stay on the phone.
- **Tape measurements** (Home → Body weight → Tape, `TapeView`): thirteen
  sites (`LiftCore.TapeSite`), `TapeMeasurement` rows in **centimeters** (schema
  V13, a lightweight stage), one per day and site; saving replaces today's and
  a blank site removes today's. The screen reads inches or centimeters by the
  weight unit; a site's 90-day line needs two readings. **Shown, never
  graded**: no goal, no colour. Send to Coach writes a day's `tm` in inches
  (newest reading per site); the backup writes `tape` (day → site → inches)
  and restores additively, the device's reading winning.
  `Tests/Fixtures/tape-share-link.txt` / `tape-share-expected.json` were
  written by LIFT web: never regenerate them.
## Training history in and out as CSV

Settings → Your data → "Import from Strong, Hevy or FitNotes" and "Export
training as a spreadsheet (CSV)". The code is `WorkoutCSV` and
`WorkoutCSVTests` pins it (build plan item 13).

**None of the three apps publishes its export format.** Their help pages say
only where the button is. The shapes the reader accepts were read from real
exports people have published, and the fixtures in `Tests/Fixtures/csv-*.csv`
are built from those shapes, not copied from a maker. So the reader is strict:
a file it can't place is refused, never half-read.

- **Strong** comes in two layouts.
  - The semicolon one is fully quoted, has a `Workout #` column and says
    `Weight (kg)`.
  - The comma one names **no unit at all**, so the import sheet asks for one
    and builds nothing until it is answered. A guess would be 2.2x wrong either
    way.
  - `Set Order` `W` is a warm-up. `D` and `F` are working sets. `Note` and
    `Rest Timer` rows are not sets.
- **Hevy** says its unit in the header (`weight_kg` or `weight_lbs`,
  `distance_km` or `distance_miles`). It writes dates as locale text in one of
  two shapes. `set_type` `warmup` is a warm-up.
- **FitNotes** says the unit on every row, and one file can mix units. It
  keeps one workout a day, with the date only. Its category becomes the
  primary muscle, except "Cardio".
- **Numbers are digits and a point only**, as every export seen writes them.
  Weights become kilograms on the way in.
- Times carry no zone in any of the files, and are read as local time.
- "Bench Press (Barbell)" splits into a name and equipment.
- **A day LIFT already has training on is left alone and counted**, never
  merged into: an imported session can't be told apart from the same one
  logged by hand. That also makes a second import of the same file add
  nothing.
- Two workouts on one day become one LIFT day.
- **Blank stays blank, on the way in.** RPE, seconds and distance are optional
  on `SetEntry`, and an empty cell is nil. A 0 in seconds or distance (and in
  Strong's RPE) is also nil: Strong fills every column a set did not use with
  0, so keeping it would put "0:00 0 m" on every bench set. Hevy's RPE keeps a
  0 it writes, as LIFT web does. Weight and reps are not optional, and an empty
  one is 0, which on `SetEntry` is the absence (see `SetEntry.display`).
  Making them optional is a schema change (see `LiftSchemaVersions.swift`).
- The export is one row per set, always in kilograms, with blanks left blank:
  nil is an empty cell, and so is a weight or reps of 0, as LIFT web writes
  them. Numbers have at most two decimals with trailing zeros dropped, and the
  point with them, so 59.999 is `60` (`WorkoutCSV.exportNumber`).
- The delimiter is counted on the header line alone, up to any line break.
  Swift reads CR LF as one `Character`, which a check for `"\n"` alone misses.

## Barcodes

The food search can scan a barcode (`BarcodeScannerView`, VisionKit's
`DataScannerViewController`: EAN-13, EAN-8 and UPC-E, read **on the device**).
The camera is used for nothing else, and what it sees never leaves the phone:
only the digits are kept, and only when the person enters a food against them.
Food search puts the search field first, then "Scan a barcode" (shown only
where scanning is supported), then "Add food by hand". A typed barcode takes
the same road as a scanned one (`BarcodeQuery`). `ScanAvailability` has a
`.needsPermission` case that asks for camera access (`AVCaptureDevice
.requestAccess`) on the first tap rather than at launch, and a refusal says
"LIFT can't use the camera right now. You can allow it in Settings."

**`Barcode` is the one rule for what a code is.** `Sources/Shared/Barcode.swift`,
in the code's order: anything but digits (spaces and hyphens aside) is refused;
the GS1 check digit is verified on 8, 12, 13 or 14 digits; then leading zeros
are stripped so UPC-A, EAN-13 and GTIN-14 spellings meet; all zeros fails. With
no symbology an 8-digit code is EAN-8 only; UPC-E is expanded only when the
scanner says it read UPC-E, because the same eight digits can be either and
guessing would file a food under another product's code.
What the form shows is `printed`: the digits as given, except that a scanned
EAN-13 of thirteen digits starting "0" shows its last twelve
(`Barcode.printedDigits`), because Vision reports a UPC-A that way and the packet
prints twelve. Display only; `normalised` is the same either way.
`Tests/Fixtures/barcodes.json` is hand-written and shared with the other
builds. Never regenerate it from Swift: a fixture the code wrote proves only
that the code agrees with itself.

**A remembered food is the person's own entry, stored per 100 g.**
`RememberedFood` (`.unique` on `code`) is schema V10, a lightweight migration
(`v9ToV10`). **`RememberedFoods` (`Sources/App/RememberedFoods.swift`) is the one
read and write path**: `find`, `remember`, `forget`. The scanner, the form,
Edit and Forget and `FoodRefResolver` all go through it, so they cannot
disagree. `remember` upserts in place and keeps `rememberedAt`; a correction
moves `updatedAt`, which is what a backup's newest-wins merge compares.
**Backups are the one deliberate exception.** `BackupStore` reads and writes
`RememberedFood` directly: `remember()` stamps `updatedAt` with now, which would
defeat the newest-wins merge, and `BackupStore` lives in `Sources/Shared` (the
widget compiles it) and cannot see `Sources/App`. Don't route backups through
`remember()`.
**`BarcodeLookup.look` is the order of answers**: the person's remembered food,
then the bundled USDA database (`BrandedFoods`), then unknown, which is "enter
it once". So a food the person entered always wins over a bundled one. A typed
code, a scanned one and the shopping list's Scan all ask it. **A barcode is
never sent anywhere**, and was not before the database either.

### The bundled database

USDA FoodData Central's branded foods (CC0), built by dugcanlift-kit (LIFT
superproject, `2026-10-29-in-house-project-2-design.md`).

- **It is in no git repository.** `Resources/branded-foods.json` is the kit's
  manifest, copied verbatim; `make foods` (`Scripts/branded-foods.sh`) downloads
  the release asset it names, checks `gz.sha256` then `db.sha256`, and unpacks it
  into the gitignored `Resources/BrandedFoods/`. A refresh is copying the new
  manifest over. Never edit it or a hash. The download is cached by file name in
  `~/Library/Caches/branded-foods`.
- **The `Lift` target only**, never the widgets, the share extension, the watch
  or the test bundle, and never `LiftReference`, so Coach carries none of it. A
  build phase verifies it (it cannot fetch: user script sandboxing is on), so a
  build or archive without it fails. `BrandedFoodsBundleTests` hashes what the
  bundle holds.
- **Opened in place, read-only, `immutable=1`**, with the system's SQLite. A
  file whose `application_id` is not "LIFT" or whose `user_version` is not 1,
  or that cannot be read, answers nothing: the code reads as unknown. Never a
  crash.
- **Figures are tenths, and NULL is unknown, never zero.**
- **`ml = 1` is a drink, per 100 ml.** It is asked for in ml or fl oz (following
  the g / oz setting), logged with `quantity` and `servingUnit` and **no
  `amountGrams`**, offered no *product* Edit (a remembered food is per 100 g),
  and left out of the watch's recent foods (the watch only asks for grams). **A
  logged drink's amount can be corrected** (see "A drink's amount" below).
- **Edit on a bundled food** opens the per-100 g form; saving remembers the
  correction, with the product's brand and serving, and logs nothing.
- The amount step starts at one serving when the file states one.
- **The source line**, "USDA branded foods, October 2026", is the file's own
  `meta.released` in the reader's locale, and is on every bundled product. LIFT
  Android says the same words. No warning about age.
- **Name search reads it, beside `food.db`** (`BrandedFoods.search`, the file's
  FTS5 `search` table: contentless, `detail=none`, `unicode61 remove_diacritics
  2`, `rowid` = the product's code, text = name + brand, so it answers only
  "which codes"; names and figures come from `products`). Additive: food.db's
  results stay, `FoodSearchView` shows **remembered foods, then food.db, then
  the products** (when food.db had no food with every word, the products that do
  come before its closest guesses). Every word typed must match, the **last as a
  prefix**, ranked `bm25` then the shorter name then the code, **30 at most**
  (`BrandedFoods.searchLimit`), off the main thread. A result is a
  `LoggableFood` built exactly like a barcode hit (`barcode:<code>` ref, name and
  brand, per-100 g / per-100 ml figures, the source line, drink handling), so
  opening it is the same amount step. A remembered food whose name or brand has
  the words ranks first, and a product the person remembered is listed once, as
  theirs (`FoodNameSearch`). **What is typed never reaches FTS5 as syntax**:
  `FoodNameQuery` cuts it into words the way `unicode61` does and sends each as
  a quoted string, because a `detail=none` table refuses phrases (a quoted
  string of two tokens, like "m&m's") and `AND` / `NEAR` / `*` / `"` must be
  words or nothing; a single character, or nothing, asks nothing, and a
  statement SQLite refuses is an empty list, never a throw. **A name typed is
  never a request.**

### A drink's amount

An entry for a drink is `amountGrams == nil` with a `servingUnit` of "ml" or
"fl oz" -- nothing else logs in either, so that pair is the mark (`DrinkAmount`,
`Sources/Shared`; no flag on the model). **`FoodEntryEdit` edits one by volume**
(`AmountMode.volume`) in the g / oz setting's unit, ml or fl oz, **whatever it
was logged in**; milliliters are the amount underneath, every figure is
rescaled by new ÷ old as a weighed entry's is, the typed figure and its unit are
written back, and **a drink is never given an `amountGrams`**. An untouched
amount changes nothing, not even by rounding (354.9 ml on screen is not a
rewrite of 12 fl oz).

**A name that ends in the amount follows it** (`FoodEntryEdit.retitled`). Android
and the browser write the amount into a logged name ("Oats, 40 g", "Cola, 355
ml"), so a restored entry has it there; this app's own entries show it beside the
name. A corrected amount, weighed or drink, rewrites that ending in the unit
shown, only where it states the amount the entry held (to the one decimal it was
written at): "Bar, 60 g" half eaten is the product's size and is left. Same rule
in all three LIFT builds.

**In a backup** it is `food[].amountMl` (BACKUP-FORMAT.md): a number above 0,
**milliliters always**, written only for a drink, never beside `amountGrams`,
omitted otherwise (never 0 or null), rounded to hundredths. `servings` stays 1
and the figures are the totals for that volume, so a reader does **not**
multiply them by `servings` when `amountMl` is there. The typed amount still
travels under `ext.ios.food[id]` (`quantity`, `servingUnit`), and on restore
those are kept **only when they say the same volume** (within 0.5 ml, for
rounding); otherwise `amountMl` is the amount, as milliliters
(`DrinkAmount.restoredAmount`) -- a drink corrected on Android or the browser
beats this phone's older copy. A file with no `amountMl` restores as it always
did (the entry is still a drink by its unit); a value that is not a positive
number, or one beside an `amountGrams`, is ignored.

**Logged entries stand alone.** An entry snapshots its own name and nutrition
(the first rule under "Conventions"), so forgetting a remembered food leaves
every entry already logged exactly as it was. The ref a barcode-found entry
carries is `barcode:<normalised code>`, for a remembered and a bundled food
alike. `FoodRefResolver.nutrition` resolves it through `RememberedFoods` only.
Recent and the watch's list are built from entries, so a forgotten food can still be offered
there: the watch's food-logged path falls back to the newest entry's own stored
values for a `barcode:` ref only (`FoodRefResolver.storedNutrition`), and then
to the bundled database by weight (`brandedNutrition`). A deleted recipe or an
unknown id stays a food this phone declines.
A `barcode:` entry is corrected like any food you typed, and correcting it never
changes the remembered food.

**The wording is shared by three builds.** These strings are the same on iPhone,
Android and web, so they change in all three or in none:
"That barcode didn't scan cleanly. Try again.", "LIFT doesn't know this barcode
yet. Enter it once and LIFT will remember it.", "A food you entered.", "USDA
branded foods, {month year}" and
the camera usage string in `project.yml`. "LIFT can't use the camera right now.
You can allow it in Settings." is this build's own wording, not one of them.
Edit and Forget (with its confirmation) read from `RememberedFoodWords`, so the
two places they appear cannot drift.

**In a backup** it is `data.rememberedBarcodes` (BACKUP-FORMAT.md), merged **by
code, newest wins**, comparing `updatedAt` in whole milliseconds. Restoring never
deletes a remembered food, the library rule, not the roster's. Codes are stored
normalised, so they have lost their leading zeros (an 11-digit UPC-A, a 7-digit
EAN-8), and `Barcode.read` would refuse that as a length. `backupCode` pads a
code to 14 digits before validating, which restores a valid length without
changing the check sum. A date that cannot be read is treated as absent rather
than crashing the restore. `droppedHeldSections` names the held foreign copies a
restore removes rather than carries (only `rememberedBarcodes` today), so an
older build's copy of the section is never written back in place of this
phone's own.

**A remembered food never goes to a coach.** `CoachShare` reads names and
nutrition off entries and never `foodRefID`, so the share carries the food by
name like any other and no code. `CoachShareRememberedFoodTests` pins it on an
itemised share, the one that lists each food, where a leaked ref would show. If
the share ever starts to carry a ref, remove it for `barcode:` refs. A
remembered food is the person's own library, and a barcode is a fact about a
product on their shelf, not something a coach asked for.

**A link says the second it was made in, and tests hold that still.**
`CoachShare.buildLink` / `buildPayload` take `now:` (default `.now`), which
decides `z` (whole seconds), `t` and the `r`..`t` window. A test that builds the
same link twice and compares must pass one `now`: two reads of the clock
straddle a second boundary about two runs in a hundred and differ in `z` alone.
That was the intermittent `testPlanLinkByteIdenticalWithNotesAndItems` (and its
twin in `PlanDayTotalsTests`); `CoachShareClockTests` pins it.

## The coach's week, beside your own log

`PlanAndLog` puts the week a coach booked beside the week this phone logged, on
**Train**, under the coach's own card for the day (`ScheduledSessionBanner`) and
above the day's own log. **LIFT web's `lift/plan-log.js` is the reference
implementation**, as `sides.js` is; `PlanAndLogTests` ports
`plan-log.test.mjs` case for case. Coach iPhone's `PlanAndLog` /
`BookedCardView` is the same idea for the other reader.

**It is a week and not a marker on a day, and the argument is load-bearing.**
Train shows one day at a time and Next is disabled past today, so a booked
Wednesday is invisible on Thursday and a booked Friday can be looked at nowhere
else on the phone. A marker on the day screen would only restate what the day
screen already shows. One day is open at a time, by default the day Train is
showing; tapping a row opens it and moves Train to it where Train can show it.
The `‹ ›` step between weeks a coach **actually booked**, disabled when there is
none -- a card that vanished on the way to an empty week would take its own
arrows with it. The week runs **Monday to Sunday** (`weekStartsOn`, a fixed
constant), never a rolling seven days, or a booked Tuesday would move out of
"this week" overnight.

**Nothing new travels.** No wire change, no new key, no new permission: the
accepted plan and the log are read exactly as they already sit in the store.
One thing *is* stored that was not -- see "Who sent it" below.

**Who sent it.** One muted line above the head, `PlanAndLog.sentBy`, a port of
web's function of the same name: the distinct coach names on the bookings
**inside this week**, first-appearance order, joined with " · ", and "From your
coach" when no plan that week carried one. A week holding one named plan and
one nameless one reads as the named one -- a plan that named nobody says
nothing about who sent the week rather than adding a second voice. The name is
the plan's `n`, which `PlanImporter` read for the accept screen and **dropped**;
it is now kept on the booking as `ScheduledSession.coachName`, which is
**schema V9** (`LiftPreCoachNameShapes` freezes what V3-V8 shipped, and
`Tests/Fixtures/v8-simulator.store` is a store the V8 binary wrote). On the
booking rather than in a `PlanSides`-style side-car because a week can hold two
coaches' plans, so it has to be readable per booking; because `ScheduledSession`
is LIFT's own model, so the column costs nothing in LiftKit or Coach iOS; and
because it is the same kind of copy `routineName` already is. Nothing is
backfilled and there is nothing to backfill from -- a booking written before
this reads nil, and nil is "From your coach", the sentence that week already
read. It is **not** on `Result` and **not** in `lines`, as web keeps it out of
`compare` and `lines`: who sent a week is a fact about the plans, not a figure
about the week. `n` is free text from somebody else's app, so it is trimmed and
its inner whitespace collapsed (HTML folds a newline in a `<p>`; a SwiftUI
`Text` does not), handed to `Text` as a `String` and never as a literal with a
name interpolated into it -- a literal is a `LocalizedStringKey` and is read as
Markdown -- and given two lines at most. A name appears **nowhere else on the
card**.

**The ask is the stored plan, never the logged sets.** `ScheduledSession` names
the date and the `Routine`; that routine's `RoutineExercise` /
`RoutinePrescribedSet` rows are what was asked, and `PlanSides` carries each
side and the named sides. It is not read off the log because starting a session
copies two-sided prescribed sets in as ordinary editable sets, and
`PlanSides.logged` keeps a prescription beside a logged exercise **only when it
says something about sides** -- so for an ordinary plan the original ask is gone
from the log the moment a set is edited, which is the whole gap this card
closes. The cost, stated: a routine the lifter then edits changes what the card
says was asked, because the routine *is* the record. Deleting one is safe --
`RoutineRemoval` takes its bookings with it.

**Days join on date and nothing else.** LIFT web uses `startedSessionId` to pick
the right session out of a day holding two; this app has no session below the
day (`WorkoutDay` is one per `dayKey`), so there is nothing to pick -- everything
logged that day is that day's log, and a lift nobody asked for falls to `Also
logged`. A session lifted the day after the one it was booked for is a booked
day with nothing logged **and** a session of its own, adjacent on screen, with
nothing claimed about the two.

**Four verdicts.** `logged`, `not logged` and `not booked` are Coach web's words
unchanged, so a lifter and their coach describe the same week the same way.
`to do` is this side's own, because only the person living the week has a day
that has not happened yet -- a day still ahead prints what it asks for (nowhere
else can) and a past day does not recite what was not done. Coach's fourth
state, `outside the log they sent`, **cannot arise here** (the log is on the
device) and Coach's footer is a sentence about somebody else, so this card has
its own: "Your coach's plan beside your own log. What else the week held, only
you know."

**Sides are the session header's own function.** `Prescription.targetsLabel` is
what `ExerciseBlock` already shows (`L 3/3 · R 2/3`, `L 4/3` when over, never
capped, an each-side exercise's ask twice its tuples), called with the same
argument, so the card and the exercise it describes cannot disagree. A day still
ahead shows `Each side · L 4 · R 3` instead, because `L 0/3` on a Friday is a
nought nobody has had the chance to earn. The plain count is
`SetSide.countsLabel(of:)`, which `ExerciseEntry.perSideCountLabel` now
delegates to: one sentence, one place.

**A set is spelled the way `SetEntry.display` spells it**, field for field --
the one deliberate divergence from the browser, whose `setText` orders distance
before duration. A card comparing two rows printed by two different formatters
would be comparing two different sentences. Both rows come from kilograms,
converted once at display. **Blank stays blank**: `[null, 5]` is "5 reps", never
"0 x 5". LIFT writes `x`, never `×`.

**Meals are stated, never answered.** A coach can book meals as well as sessions
(`m`), and accepting a plan files them as `PlannedMeal`s beside the ones placed in
Cook. The card lists the ones a coach booked -- `Dinner · Beef Chilli ·
2 servings`, under `Meals`, with `2 meals booked` on the day row and
`3 meals booked` in the head -- and says **nothing whatever about what was
eaten**. Coach's card does the other half too: the foods a client stamped with
that slot, a count above them so `Nothing logged at lunch` cannot read as `they
ate nothing`, and a note disclaiming a join Coach cannot make. None of that half
is here: the food log is on Food, dated, and reading it back to the lifter in the
third person tells them nothing they did not already know. So no per-slot verdict,
no food count, no macros beside a booked dish, no figure for meals eaten, and no
meal footer. **`PlannedMeal.loggedFoodEntryID` means this device really does know
a planned meal was logged, and it is still not printed**: a tick on some rows and
a blank on the rest is a score with the numbers filed off, and Cook's own plan
already shows it where `Log it` can act on it. `PlanAndLogTests` reads the card
with no dish logged, one logged and both, and pins the three as identical lines --
and reads `PlanAndLog.swift`'s own source for the tokens too.

What that leaves is the thing no other screen gives: **the food booked for a day
you cannot reach.** Cook's plan shows seven days from today and Train shows one.
`to do` carries a booked meal as it carries a session, a past day booked only for
food carries **no verdict word at all** (`DayState.meals`, the one state with no
word -- there is no `not logged` for a meal), and **a plan of meals with no
training is now a card** where before there was none. A day booked for food that
was trained anyway is **one row** (`… · not booked · 2 meals booked`), because
tapping a row moves Train by date. Once meals are in the head the training figure
says what it counts (`3 training days, 1 logged`), so `logged 1` cannot be read
against the total.

**Only a coach's meals, and `PlanMeals` is what tells them apart.** A dinner the
lifter placed is theirs to move, and holding it up on a card headed "your coach's
plan" would make an expectation out of their own note-taking. Not a property on
`PlannedMeal`: that is **LiftKit's shared `@Model`**, so a column there is a
schema change for this app *and* Coach iOS and would mean freezing the recipe
models in every version since V2. It is a preference-sized side-car in
`UserDefaults` keyed by the row's own id, exactly as `PlanSides` is and at the same
cost -- nothing sweeps it when a planned meal is deleted, which is bounded and
read by nothing, because the card asks the question of the meals it already holds.
`PlanAndLogStore.meals` hands `compare` **both kinds** and `bookedMeals` drops the
lifter's own, so the rule is tested rather than hidden in a fetch. In the
**backup** it is LIFT web's spelling and shape: `fromCoach` on a `plan[]` row, the
coach's name or `true`, omitted entirely for the lifter's own and read leniently,
so one file moves between the three builds and a restore does not empty the meals
half of the card. LIFT for Android has two fields on its own `PlannedMeal`
(`fromCoach`, `coachName`) and writes the same key. **A week a coach booked no
meals in reads exactly as it did**, which `PlanAndLogTests` pins line for line,
all 35 of them, against the card as it shipped; LIFT web and LIFT for Android pin
the same 35.

**Nobody is graded.** No score, no percentage, no streak, no colour on a day
nothing was logged against, nothing carried between weeks and nothing comparing
anything. `PlanAndLog.lines` flattens every sentence the card can produce so
`testNothingInThisCardTellsALifterWhatToDo` and
`testNothingHereAggregatesAWeekIntoAScore` hold the whole screen to that list
rather than an eye holding one render of it. **A week that books nothing is no
card at all** -- never an empty frame explaining itself, and never a week of
your own training held up against a plan nobody wrote.

## The Apple Watch app

LIFT for Apple Watch is a target of this project, not a separate app. It moved
here from `dugcanlift-lift-watch` (history kept, by `git subtree`) in 2026-09;
that repo is Wear OS only now. `Watch/README.md` has the detail.

- **Layout.** `Watch/LiftWatch` is the watchOS target `LiftWatch` (scheme
  `LiftWatch`, product `LiftWatch.app`, shown as LIFT). `Watch/LiftWatchKit` is its Swift package,
  named `LiftWatchKit` because dugcanlift-kit's package is already `LiftKit` and
  Xcode takes a local package with a remote one's name for an override of it.
  Its products are `LiftKit` (the watch's domain; the module name the watch
  imports) and `LiftSync`. `Watch/contracts` holds the two schema files.
- **One set of wire types.** `SyncEnvelope`, `WorkoutPlan` and its parts,
  `SessionHeartRate`, `RecentFoodsSnapshot` and `WatchFood` live once, in
  `LiftSync`, and both apps compile that copy: this app links the `LiftSync`
  product alone (never `LiftKit`, which would bring the watch's domain and its
  food library into the phone). There is no mirror to keep in step any more.
  A change to them is still a wire change, because a phone and a watch can run
  different builds: add fields as optional, absent-when-nil keys, never rename.
  `SchemaConformanceTests` checks the types against `Watch/contracts/*.json` in
  both directions; update the schema in the same change.
- **Bundle ids.** `com.dugcanlift.lift.watchkitapp`, companion of
  `com.dugcanlift.lift` (`WKCompanionAppBundleIdentifier`), embedded at
  `Lift.app/Watch/LiftWatch.app`. `WKRunsIndependentlyOfCompanionApp` keeps it
  usable with no phone. Being the companion is what makes the two `WCSession`
  peers; the old `WKWatchOnly` `com.dugcanlift.watch` never was, and nothing
  either side sent it arrived.
- **One version.** The watch and widget targets set no version of their own and
  every Info.plist reads `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`: App
  Store validation rejects an embedded watch app whose version differs from
  the app's. Never give a target its own.
- **Signing on the free team.** The watch needs HealthKit and an App Group of
  its own (`group.com.dugcanlift.watch`, shared only with its complications);
  nothing a free Personal Team cannot sign. `make device-build` swaps in
  `Config/Lift-free.entitlements` through `FREE_TEAM_ENTITLEMENTS`, and
  `Config/LiftWatch-free.entitlements` / `Config/LiftWatchWidgets-free.entitlements`
  are the watch targets' own free variants; `make signing` shows each target and
  the file it signs with.
  The first device build registers the App ID `com.dugcanlift.lift.watchkitapp`
  and needs `-allowProvisioningUpdates`, which `make device-build` passes. Free
  teams cap new App IDs per week and active apps per device.
- **Simulator.** `make watch-run` installs the embedded app on the watch
  simulator paired with `$(SIM)` with `simctl install`, because the simulator
  does not do it the way a real iPhone's Watch app does. **`transferUserInfo` is
  never delivered between a paired iPhone and watch simulator**, either way
  (Apple DTS; the payload reaches the peer's `wcd` and is dropped): on a
  simulator only `sendMessage` and application context work. Anything queued —
  a plan pushed while the watch app was closed, a food logged while this app
  was not running — can only be checked on real devices. The watch's DEBUG
  `LIFT_SYNC_ENVELOPE` launch variable exists for that gap.
- **HealthKit** authorization is per bundle id: the move asks again on the
  watch, and the watch's Info.plist carries its own usage strings. Its read
  string also says the step count is read to show on the LIFT face.
- **The face.** The watch app's first screen is the LIFT Face, and
  `LiftWatchWidgets` (the `LiftToday` rectangular and `LiftSteps` circular and
  corner complications) puts the same state on Apple's own faces, since a third
  party cannot ship a watch face. Day mode by default, workout mode while a
  session runs. The phone adds `dayGoals` and `dayTotals` to the application
  context (`WatchDayFeed`, pushed on every write at the store, on a goal change
  and when the app becomes active, always before the acknowledgement it pairs
  with). The watch keeps a 7-day ledger of what it logged itself
  (`DayLedger`, never touched by export, acknowledge or clear; acknowledge
  marks, never deletes) and shows the phone's total plus what the phone has not
  counted. The totals also carry `watchFoodIDs`, the watch foods the phone has
  stored (`WatchFoodLogReceipts.recent`, the newest 50), so a food is never
  counted twice when the totals reach the watch before the acknowledgement;
  the key is optional both ways (`DayTotalsReconciler`). `LiftFace` in `LiftWatchKit` holds the rules with no view in it;
  `Watch/FaceShared` holds the lines both targets draw. Rules to keep: a total
  over two hours old says "as of h:mm"; rest travels as an end time, never
  seconds left; steps are never a confident zero (`StepsResolver`); a
  `liftwatch://` link never interrupts a recording or a lift
  (`WatchLinkAction`); the extension links `LiftFace` and `LiftSync` only
  (`FaceTargetsTests`). The session reaches the face through
  `WorkoutFacePublisher` (LiftKit): the watch's session model forwards its
  draft, guided position, rest, kg/lb and RIR setting to the property of the
  same name, and a change to any of them republishes once. A complication's
  snapshot is `SnapshotSource.resolve` (a preview is the sample, anything else
  the real day) and the rest line is `WorkoutFaceSnapshot.restLine` (the app's
  "01:12", or the end time for the system to count); tests run all three, so
  do not pin them by reading source files. **Steps and the App Group are new on the privacy page**
  (`dugcanlift-site/app-privacy.md`), and that page changes before this ships.
  Both the watch app and the extension declare `UserDefaults` with reason
  `1C8F.1` (the App Group's defaults) in their own `PrivacyInfo.xcprivacy`;
  `PermissionPinTests` pins the entitlements and the usage-description keys.
  `Watch/README.md` has the detail and what only hardware can show.
- **A finished session comes home whole, and is stored as an ordinary
  workout.** `SESSION_FINISHED` carries a `session` payload — every exercise,
  every set with its weight in kilograms, reps, RPE, warmup flag and **side**,
  the local day it belongs to and the heart rate — because a phone in a locker
  is reachable for none of it, so there is deliberately no streamed
  `SET_LOGGED`. `WatchSessionImporter` decides what happens to it, out of the
  `WCSession` delegate for the reason `LiftProgression` is out of a view: a new
  session is appended to its day (a day may already hold a workout logged
  here), a repeat is not stored twice, and a newer revision replaces an earlier
  import **only while this phone has not edited those rows since** — a
  fingerprint taken at import and re-derived, so "the watch never silently
  overwrites newer phone edits" is code and not a comment. The day is the
  watch's `performedOn` unless it is more than a day ahead of this phone or a
  fortnight behind it, in which case the session is filed under today rather
  than under a broken clock's year; it is never dropped. The watch keeps the
  session in `UnsentSessionLog` until the acknowledgement arrives, so nothing
  is lost if this app is never opened.
- **Heart rate per set** (LIFT superproject `2026-10-28-build-plan.md` item
  16): the highest bpm the watch measured around each set, shown and never
  graded. **The rule is `SetHeartRate`** in `LiftWatchKit`, a pure function:
  a window ends 20 s after the set's tick or at the next tick, starts at the
  previous tick or the session's start, never more than 5 minutes back, both
  ends inclusive; no reading in it is no figure, never 0. It is checked against
  `Tests/LiftKitTests/Fixtures/heart-rate-per-set.json`, worked by hand and
  shared with `dugcanlift-lift-watch`'s Kotlin port: never regenerate it from
  either port. `LiftingSessionRecorder` keeps the last ten minutes of readings
  in memory only, from an anchored query (the builder's statistics give only
  the newest reading of a batch), and the figure lands on `DraftSet.maxBpm`
  when its window closes -- higher only, and not a revision. On the wire it is
  `maxBpm` on a performed set, a positive integer, absent when not recorded.
  **On the iPhone it is a side-car, not a column**: `WorkoutHeartRates`, a JSON
  file in Application Support keyed by set id (and each session's pair by day
  id), written by `WatchSessionImporter` after the store saves and swept of
  sets and days that are gone on each import. In a backup a set carries
  `maxBpm`, and a day of one watch session carries `averageBpm` / `maxBpm` in
  whole bpm on its common `workouts[]` record, LIFT for Android's shape; only a
  day of two or more keeps a list in `ext.ios.workouts[id].heartRate`, with the
  common pair left off, because a merged average nobody measured is never
  written. On restore that list wins, and otherwise the common pair is the
  day's one session, either half on its own. The
  importer and `WatchSyncReceiver` take the store with **no default**: the
  importer sweeps it against the context it is handed, so a test that took
  `.shared` would empty the test host's. A phone-led session gets no figure:
  no phone reads heart rate from Apple Health. Nothing goes to a coach, LIFT
  web or a CSV. The words are `HeartRateWords` in `LiftSync`, which both apps
  compile: "max 142 bpm" and "Heart rate: average 118 · max 156 bpm", the
  Android builds' too -- change them everywhere or nowhere.
- **The shopping list is on the watch** (LIFT #5, plan 4): Shopping on the
  watch's start screen shows the phone's list -- derived and added lines,
  ticks, notes -- grouped by aisle whatever the phone's switch says.
  `SHOPPING_LIST_PUSHED` carries a `ShoppingListSnapshot` (`LiftSync`,
  `Watch/contracts/shopping-list.schema.json`, and the same shape in
  `workout-sync.schema.json`'s `$defs`): sections `{aisle, heading, lines}`,
  a line `{key, name, amounts, note?, ticked}`, at most 200 lines and 80 UTF-8
  bytes a string. `key` is the tick key, `added:<lowercase id>` for an added
  line. The phone builds it in `ShoppingWatchSync` and pushes on activation,
  on coming to the front, on the watch's `PLAN_REQUEST`, after a tick, and on
  any save or day change that changes it (`watchShoppingHash`). A
  `SHOPPING_TICK` is applied through `ShoppingListEdits.toggle` only when it is
  newer than the phone's own last change to that key (`ShoppingTickTimes`,
  `shoppingTickAt`), and the list goes back either way. The watch keeps the
  newest list in a file (`ShoppingListStore`), never adds or removes a line,
  and carries no aisle table.
- **A food is stored once and acknowledged.** A watch-logged food arrives as
  `FOOD_LOGGED`; `WatchSyncReceiver` stores each one-shot id once
  (`WatchFoodLogReceipts`) and answers with a `WORKOUT_SYNC_ACK` under that id,
  which takes the food out of the watch's standalone, exportable log. Never
  acknowledge a food that was not saved: until the ack, the watch may hold the
  only copy.
- **Effort as RIR follows the phone.** The plan carries an optional
  `effort: "rir"` while the phone's "Show effort as RIR" is on, omitted
  otherwise, so a plan from anyone who leaves it off is byte for byte what it
  was. The watch keeps the newest plan's answer (`showsRIR`) so free entry
  reads the same, and its stepper reads RIR 4...0 while still logging RPE
  6...10. `PlanFormat.effort*` is a port of LiftCore's `Effort` (the package
  does not link LiftCore), checked against the kit's `effort-cases.json` in
  `Watch/LiftWatchKit/Tests/LiftKitTests/Fixtures`.

## Constraints

- iOS 17.0 minimum (SwiftData).
- No backend. No remote push — reminders are local notifications via
  `UNUserNotificationCenter`.
- Everything must work fully offline, including food and exercise search.
- Widgets cannot open SQLite. They render from SwiftData snapshot fields only.

## Shared code lives in LiftKit

Domain models, wire codecs, the theme and day keys live in
`dugcanlift-kit`, not here. Two products, and the split matters:

- **`LiftCore`** — no SQLite dependency, so LIFT's widget extension can
  link it.
- **`LiftReference`** — GRDB and the 2.3 MB of reference databases. Apps
  only. Adding this to a widget target would hand it a SQLite dependency
  and data it never opens.

A change there reaches two shipped apps. `@Model` types are shared, so a
property change is a schema change for both — and `lift-ios`'s
`LiftSchemaVersions.swift` explains what that costs.

Day keys are **local**, and day arithmetic goes through `Calendar`. Never
`now - days * 86400`: it repeats a day across a DST fall-back.
