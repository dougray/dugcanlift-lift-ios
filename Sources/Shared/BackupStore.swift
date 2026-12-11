import Foundation
import SwiftData
import LiftCore

/// Reads and writes the backup file the user saves from Settings.
///
/// The format is documented in the site repo at `coach/BACKUP-FORMAT.md` and is
/// shared with the web and Android versions of LIFT. With no account and no
/// server, a file the user keeps is the only way a log survives a reinstall,
/// and the only way it moves to another platform.
///
/// This app's model is richer than the common shape in places and poorer in
/// others, so anything that does not fit travels under `ext.ios`, keyed by the
/// id of the record it belongs to. The same rule applies in reverse: an `ext`
/// block belonging to another platform is read in, held, and written back out
/// untouched, so a round trip through here cannot quietly strip what an Android
/// phone recorded.
enum BackupStore {

    static let version = 1
    static let app = "lift"
    static let lbPerKg = 2.2046226218

    struct RestoreResult {
        let added: Int
        let ok: Bool
        let problem: String?
    }

    // MARK: - Building

    /// - Parameter defaults: where the preferences and the side-cars this file
    ///   carries are read from (the goal, the step goal, the weight unit, and
    ///   `PlanMeals`). `.standard` is the app; a test passes its own suite.
    /// - Parameter heartRates: the Apple Watch's heart rate beside the store
    ///   (`WorkoutHeartRates`), read only.
    static func build(context: ModelContext, keepingForeignExt foreign: [String: Any] = [:],
                      defaults: UserDefaults = .standard,
                      heartRates: WorkoutHeartRateStore = .shared) throws -> Data {
        // An `outdoor` section an earlier build held as foreign data becomes
        // this app's own before anything is read, so this save writes it from
        // the store rather than dropping it. See `absorbPreservedOutdoor`.
        absorbPreservedOutdoor(context: context)

        let days = try context.fetch(FetchDescriptor<WorkoutDay>())
        let food = try context.fetch(FetchDescriptor<FoodEntry>())
        let measurements = try context.fetch(FetchDescriptor<BodyMeasurement>())
        let tapeRows = try context.fetch(FetchDescriptor<TapeMeasurement>())

        var data: [String: Any] = [:]
        var iosFood: [String: Any] = [:]
        var iosDays: [String: Any] = [:]
        var iosExercises: [String: Any] = [:]
        var iosSets: [String: Any] = [:]

        // ---- food ----
        data["food"] = food.map { entry -> [String: Any] in
            let facts = entry.nutrition
            let key = entry.id.uuidString

            // The amount as typed ("140" of "g") is this app's own. The common
            // `servings` beside it means something else -- see below.
            var extras: [String: Any] = [
                "servingUnit": entry.servingUnit,
                "foodRefID": entry.foodRefID,
                "quantity": entry.quantity
            ]
            entry.brand.map { extras["brand"] = $0 }
            entry.servingGrams.map { extras["servingGrams"] = $0 }
            // Still written here as well as in the common shape below: a LIFT
            // iOS build from before the common fields reads sugar and sodium
            // only from ext.ios, and a backup is how someone moves to a phone
            // that may not be updated yet.
            facts.sugarG.map { extras["sugarG"] = $0 }
            facts.sodiumMg.map { extras["sodiumMg"] = $0 }
            entry.healthKitUUID.map { extras["healthKitUUID"] = $0.uuidString }
            iosFood[key] = extras

            // amountGrams lives in the common shape, not ext.ios: LIFT
            // Android also has this field and writes it at the top level
            // of its own food[] objects (its JSON encoder has no
            // common/extras split at all), so nesting it under an
            // iOS-only extras block here would make a backup taken on
            // either platform silently lose the field when restored on
            // the other. See coach/BACKUP-FORMAT.md in dugcanlift-site.
            var common: [String: Any] = [
                "id": key,
                "name": entry.name,
                // Android and the browser multiply the figures by `servings`,
                // and this app's are already totals: one serving of them.
                "servings": 1,
                "calories": Int(facts.calories.rounded()),
                "proteinG": Int(facts.proteinG.rounded()),
                "fatG": Int(facts.fatG.rounded()),
                "carbsG": Int(facts.carbsG.rounded()),
                "fiberG": Int((facts.fiberG ?? 0).rounded()),
                "date": entry.dayKey,
                "loggedAt": Int(entry.loggedAt.timeIntervalSince1970 * 1000),
                "meal": entry.mealType.rawValue.uppercased()
            ]
            entry.amountGrams.map { common["amountGrams"] = $0 }
            // A drink logged from a per-100 ml product has no weight; its
            // volume is `amountMl` -- milliliters whatever the person sees,
            // never beside `amountGrams` (BACKUP-FORMAT food[]). `servings`
            // stays 1 and the figures are the totals for that volume. The
            // typed amount ("12" "fl oz") still travels under ext.ios.
            DrinkAmount.backupMilliliters(of: entry).map { common["amountMl"] = $0 }
            // Saturated fat, sugar and sodium under the names every LIFT client
            // reads (BACKUP-FORMAT food[]), on the same basis as the macros
            // beside them. Unrounded, and absent when unknown — never 0.
            addNutrientDetails(facts, to: &common)
            return common
        }

        // ---- workouts ----
        let rates = heartRates.rates
        data["workouts"] = days.map { day -> [String: Any] in
            let dayKey = day.id.uuidString
            var dayExtras: [String: Any] = ["focus": day.focus.rawValue]
            day.liveStartedAt.map { dayExtras["liveStartedAt"] = Int($0.timeIntervalSince1970 * 1000) }
            day.liveEndedAt.map { dayExtras["liveEndedAt"] = Int($0.timeIntervalSince1970 * 1000) }
            day.healthKitUUID.map { dayExtras["healthKitUUID"] = $0.uuidString }
            // A watch session's average and max. One session on the day --
            // the ordinary case -- is `averageBpm` / `maxBpm` in whole bpm on
            // the common record below, LIFT for Android's spelling and shape,
            // so the line survives a trip through the other build. Two or
            // more stay a list under ext.ios and the common fields are left
            // off: a merged average nobody measured is never written.
            // Omitted entirely when none.
            let sessions = rates.sessions(on: day.id)
            var commonPair: [String: Any] = [:]
            if sessions.count == 1, let only = sessions.first {
                only.averageBpm.flatMap(Self.roundedBpm).map { commonPair["averageBpm"] = $0 }
                only.maxBpm.flatMap(Self.roundedBpm).map { commonPair["maxBpm"] = $0 }
            } else if sessions.count > 1 {
                dayExtras["heartRate"] = sessions.map { session -> [String: Any] in
                    var row: [String: Any] = ["sessionId": session.sessionID.uuidString]
                    session.averageBpm.map { row["averageBpm"] = $0 }
                    session.maxBpm.map { row["maxBpm"] = $0 }
                    return row
                }
            }
            iosDays[dayKey] = dayExtras

            let exercises = day.orderedExercises.map { exercise -> [String: Any] in
                let exKey = exercise.id.uuidString
                var exExtras: [String: Any] = [
                    "exerciseRefID": exercise.exerciseRefID,
                    "orderIndex": exercise.orderIndex
                ]
                exercise.primaryMuscle.map { exExtras["primaryMuscle"] = $0 }
                iosExercises[exKey] = exExtras

                let sets = exercise.orderedSets.map { set -> [String: Any] in
                    let setKey = set.id.uuidString
                    var setExtras: [String: Any] = [
                        "orderIndex": set.orderIndex,
                        "isWarmup": set.isWarmup
                    ]
                    set.completedAt.map { setExtras["completedAt"] = Int($0.timeIntervalSince1970 * 1000) }
                    iosSets[setKey] = setExtras

                    var payload: [String: Any] = ["id": setKey, "reps": set.reps]
                    if set.weightKg > 0 {
                        payload["weightLb"] = (set.weightKg * lbPerKg * 10).rounded() / 10
                    }
                    set.rpe.map { payload["rpe"] = $0 }
                    // A warm-up in the common shape, every LIFT build's
                    // spelling: `true`, and omitted when false -- never
                    // `false`, never `null`. Still written under ext.ios too,
                    // where a build from before the common field reads it.
                    if set.isWarmup { payload["isWarmup"] = true }
                    // `side` is "left" or "right" and is omitted entirely when
                    // both — a named field in the common shape, not a bitfield
                    // and not an ios extra, because all three platforms read
                    // it and a backup is a file a person can open. A file
                    // written before per-limb logging has no key here and
                    // restores as both, which is what those sets always meant.
                    set.side.map { payload["side"] = $0.backupValue }
                    // The highest heart rate an Apple Watch measured around
                    // the set, in whole bpm, under the wire's name and LIFT
                    // for Android's. Omitted when not recorded -- never 0 --
                    // so a file with no watch sessions is what it was.
                    rates.maxBpm(of: set.id).map { payload["maxBpm"] = $0 }
                    return payload
                }

                return [
                    "id": exKey,
                    "name": exercise.name,
                    "equipment": exercise.equipment ?? "",
                    "note": "",
                    "sets": sets
                ]
            }

            return [
                "id": dayKey,
                "date": day.dayKey,
                "name": day.name,
                "note": "",
                "startedAt": Int(day.date.timeIntervalSince1970 * 1000),
                "exercises": exercises
            ].merging(commonPair) { kept, _ in kept }
        }

        // ---- bodyweight ----
        // The common shape is a flat date → pounds map. The richer record, with
        // body fat and the HealthKit link, rides in ext.
        var weights: [String: Double] = [:]
        var iosMeasurements: [[String: Any]] = []
        for measurement in measurements {
            if let kg = measurement.weightKg {
                weights[measurement.dayKey] = (kg * lbPerKg * 10).rounded() / 10
            }
            var record: [String: Any] = [
                "id": measurement.id.uuidString,
                "dayKey": measurement.dayKey,
                "recordedAt": Int(measurement.recordedAt.timeIntervalSince1970 * 1000)
            ]
            measurement.weightKg.map { record["weightKg"] = $0 }
            measurement.bodyFatPercent.map { record["bodyFatPercent"] = $0 }
            measurement.healthKitUUID.map { record["healthKitUUID"] = $0.uuidString }
            iosMeasurements.append(record)
        }
        data["weights"] = weights

        // ---- tape ----
        // Day -> backup site name -> inches, rounded to 0.01 by the kit's rule
        // (BACKUP-FORMAT `tape`). This app stores centimeters; the file is
        // inches always. Omitted when there are none.
        if let tape = tapeSection(tapeRows) { data["tape"] = tape }

        // ---- coach, goal and settings ----
        // All AppStorage rather than SwiftData: single-valued, tiny, and needed
        // before the store has loaded anything.
        data["coach"] = [
            "email": CoachShare.Settings.email,
            "you": CoachShare.Settings.lifterName,
            "id": CoachShare.Settings.lifterID,
            "weeks": CoachShare.Settings.weeks,
            "itemised": CoachShare.Settings.itemisedFood
        ]

        if defaults.bool(forKey: "goalIsSet") {
            data["goal"] = [
                "calories": Int(defaults.double(forKey: "goalCalories").rounded()),
                "proteinG": Int(defaults.double(forKey: "goalProtein").rounded()),
                "fatG": Int(defaults.double(forKey: "goalFat").rounded()),
                "carbsG": Int(defaults.double(forKey: "goalCarbs").rounded()),
                "fiberG": Int(defaults.double(forKey: "goalFiber").rounded())
            ]
        }

        // AppStorage defaults are not written to UserDefaults until something
        // changes them, so `double(forKey:)` answers 0 for a step goal the user
        // has simply never edited. Fall back to the same default the UI shows.
        let stepGoal = defaults.object(forKey: "goalSteps") as? Double ?? 10_000
        data["settings"] = [
            "stepGoal": Int(stepGoal),
            "weightUnit": defaults.string(forKey: "weightUnit") ?? WeightUnit.pounds.rawValue
        ]

        // ---- recipes and the meal plan ----
        // The common shape is what LIFT web and Android already store, so the
        // work here is spelling: recipeID -> recipeId, dayKey -> date,
        // sourceURL -> sourceUrl, isOptional -> optional, lower-case meal types
        // -> upper. What the common shape has no field for goes under ext.ios.
        var iosRecipes: [String: Any] = [:]
        var recipeRecords: [[String: Any]] = []
        // Tags are a side-car beside the recipe (`RecipeTagStore`); in the file
        // they are `tags` on the recipe, every build's spelling, left out
        // when there are none.
        let recipeTags = RecipeTagStore(defaults: defaults).all()
        for recipe in try context.fetch(FetchDescriptor<Recipe>()) {
            let key = recipe.id.uuidString
            var record: [String: Any] = [
                "id": key,
                "name": recipe.name,
                "servings": recipe.servings,
                "steps": recipe.steps,
                "importedAt": Int((recipe.createdAt.timeIntervalSince1970 * 1000).rounded())
            ]
            recipe.totalWeightGrams.map { record["totalWeightGrams"] = $0 }
            if let tags = recipeTags[recipe.id], !tags.isEmpty { record["tags"] = tags }
            recipe.sourceURL.map { record["sourceUrl"] = $0.absoluteString }
            recipe.sourceAuthor.map { record["sourceAuthor"] = $0 }
            recipe.sourceTranscript.map { record["sourceTranscript"] = $0 }
            recipe.prepMinutes.map { record["prepMinutes"] = $0 }
            recipe.cookMinutes.map { record["cookMinutes"] = $0 }

            var extras: [String: Any] = [:]
            if let facts = recipe.nutritionPerServing {
                var nutrition = nutritionRecord(facts)
                // Recipe-level on iOS, nutrition-level everywhere else.
                nutrition["estimated"] = recipe.nutritionIsEstimated
                record["nutritionPerServing"] = nutrition
                // Also under ext.ios, for an older LIFT iOS build — see food.
                facts.sugarG.map { extras["sugarG"] = $0 }
                facts.sodiumMg.map { extras["sodiumMg"] = $0 }
            }

            var foodRefs: [String: Any] = [:]
            let ingredients = (recipe.ingredients ?? []).sorted { $0.sortOrder < $1.sortOrder }
            record["ingredients"] = ingredients.enumerated().map { index, ingredient -> [String: Any] in
                var line: [String: Any] = ["rawText": ingredient.rawText, "optional": ingredient.isOptional]
                ingredient.item.map { line["item"] = $0 }
                ingredient.qty.map { line["qty"] = $0 }
                ingredient.unit.map { line["unit"] = $0 }
                ingredient.grams.map { line["grams"] = $0 }
                ingredient.note.map { line["note"] = $0 }
                ingredient.foodRefID.map { foodRefs[String(index)] = $0 }
                return line
            }
            if !foodRefs.isEmpty { extras["ingredientFoodRefIDs"] = foodRefs }
            if !extras.isEmpty { iosRecipes[key] = extras }
            recipeRecords.append(record)
        }
        data["recipes"] = recipeRecords

        var iosPlan: [String: Any] = [:]
        // Which meals a coach booked travels too, or a restore would empty the
        // meals half of the week card while leaving the meals themselves behind.
        // `fromCoach` is LIFT web's own spelling and LIFT web's own shape -- the
        // coach's name, or `true` for a plan that named nobody -- so one file
        // moves between the three builds. See `PlanMeals`.
        let planMeals = PlanMeals.load(from: defaults)
        data["plan"] = try context.fetch(FetchDescriptor<PlannedMeal>()).map { meal -> [String: Any] in
            let key = meal.id.uuidString
            var record: [String: Any] = [
                "id": key,
                "recipeId": meal.recipeID.uuidString,
                "recipeName": meal.recipeName,
                "date": meal.dayKey,
                "meal": meal.mealType.rawValue.uppercased(),
                "servings": meal.servings,
                "loggedFoodEntryId": meal.loggedFoodEntryID.map { $0.uuidString as Any } ?? NSNull()
            ]
            if planMeals.isFromCoach(meal) {
                record["fromCoach"] = planMeals.coachName(of: meal) ?? true
            }
            meal.amountGrams.map { record["amountGrams"] = $0 }
            meal.snapshotNutrition.map { record["snapshotNutrition"] = nutritionRecord($0) }
            meal.snapshotNutritionPerGram.map { record["snapshotNutritionPerGram"] = nutritionRecord($0) }
            iosPlan[key] = ["plannedFor": Int((meal.plannedFor.timeIntervalSince1970 * 1000).rounded())]
            return record
        }

        // ---- outdoor ----
        // BACKUP-FORMAT.md `outdoor[]`, in LIFT for Android's field names, as
        // LIFT web's outdoor.js toBackup writes them. A recording still in
        // progress is never written. Two things have no field in the common
        // shape: active calories, which ride in ext.ios, and a point's vertical
        // accuracy, which is not carried at all -- it only says how far to
        // trust an altitude, and a missing altitude is already `null`.
        var iosOutdoor: [String: Any] = [:]
        let activities = try context.fetch(FetchDescriptor<OutdoorActivity>(sortBy: [SortDescriptor(\.startedAt)]))
        data["outdoor"] = activities.compactMap { activity -> [String: Any]? in
            guard let endedAt = activity.endedAt else { return nil }
            let key = activity.id.uuidString
            activity.activeCalories.map { iosOutdoor[key] = ["activeCalories": $0] }
            var record: [String: Any] = [
                "id": key,
                "activityType": activity.activityType.rawValue.uppercased(),
                "startedAtEpochMs": epochMs(activity.startedAt),
                "endedAtEpochMs": epochMs(endedAt),
                "distanceMeters": activity.distanceMeters,
                "elevationGainMeters": activity.elevationGainMeters,
                "routePoints": activity.routePoints.map { point -> [String: Any] in
                    [
                        "latitude": point.latitude,
                        "longitude": point.longitude,
                        // CoreLocation marks an altitude it could not measure
                        // with a negative vertical accuracy; the file says null.
                        "altitudeMeters": point.verticalAccuracyMeters < 0 ? NSNull() as Any : point.altitudeMeters,
                        "recordedAtEpochMs": epochMs(point.recordedAt),
                        "horizontalAccuracyMeters": point.horizontalAccuracyMeters
                    ]
                }
            ]
            // A run's heart rate, LIFT's own spelling from sets and sessions;
            // each key is left out when there is no figure, never written as 0.
            activity.averageBpm.map { record["averageBpm"] = $0 }
            activity.maxBpm.map { record["maxBpm"] = $0 }
            activity.heartRateSource.map { record["heartRateSource"] = $0 }
            return record
        }

        // ---- remembered foods ----
        // BACKUP-FORMAT.md `rememberedBarcodes[]`, one row per food entered
        // against a barcode: `code` (normalised digits), `name`, `brand` and
        // `servingGrams` each omitted when nil, `per100g` in the `food[]`
        // spellings with every optional nutrient omitted when unknown (never
        // 0), and `rememberedAt` / `updatedAt` in epoch ms. Omitted entirely
        // when there are none. Never in a share to a coach. Restored by
        // `restoreRememberedFoods`, newest `updatedAt` winning.
        let remembered = try context.fetch(FetchDescriptor<RememberedFood>(sortBy: [SortDescriptor(\.code)]))
        if !remembered.isEmpty {
            data["rememberedBarcodes"] = remembered.map { food -> [String: Any] in
                var row: [String: Any] = [
                    "code": food.code,
                    "name": food.name,
                    "per100g": nutritionRecord(food.per100g),
                    "rememberedAt": epochMs(food.rememberedAt),
                    "updatedAt": epochMs(food.updatedAt)
                ]
                food.brand.map { row["brand"] = $0 }
                food.servingGrams.map { row["servingGrams"] = $0 }
                return row
            }
        }

        // ---- the shopping list's own lines and notes ----
        // `shoppingItems[]` and `shoppingNotes[]` (BACKUP-FORMAT.md), each
        // omitted when empty. Ticks are not written: see `neverBackedUp`.
        // Restored by `restoreShopping`, merged so an older file never
        // deletes anything.
        let shoppingItems = try context.fetch(FetchDescriptor<AddedShoppingItem>())
        if let section = ShoppingBackup.itemsSection(shoppingItems.map(ShoppingRows.Added.init)) {
            data["shoppingItems"] = section
        }
        let shoppingNotes = try context.fetch(FetchDescriptor<ShoppingNote>())
        if let section = ShoppingBackup.notesSection(shoppingNotes.map { (key: $0.itemKey, text: $0.text) }) {
            data["shoppingNotes"] = section
        }

        // A section another client wrote that this app does not store goes back
        // out as it came in. Added last-wins-never: it can only fill a key this
        // app did not write, so a preserved copy cannot roll back real data. A
        // copy of a section in `droppedHeldSections` is never carried: see there.
        for (section, value) in storedForeignData()
        where data[section] == nil && !droppedHeldSections.contains(section) && !neverBackedUp.contains(section) {
            data[section] = value
        }

        var ios: [String: Any] = [:]
        if !iosRecipes.isEmpty { ios["recipes"] = iosRecipes }
        if !iosPlan.isEmpty { ios["plan"] = iosPlan }
        if !iosFood.isEmpty { ios["food"] = iosFood }
        if !iosDays.isEmpty { ios["workouts"] = iosDays }
        if !iosExercises.isEmpty { ios["exercises"] = iosExercises }
        if !iosSets.isEmpty { ios["sets"] = iosSets }
        if !iosMeasurements.isEmpty { ios["measurements"] = iosMeasurements }
        if !iosOutdoor.isEmpty { ios["outdoor"] = iosOutdoor }

        // Anything another platform left behind is carried through untouched.
        var ext = foreign.isEmpty ? storedForeignExt() : foreign
        ext["ios"] = ios

        let root: [String: Any] = [
            "v": version,
            "app": app,
            "saved": Self.todayKey(),
            "data": data,
            "ext": ext
        ]

        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    // MARK: - Restoring

    /// - Parameter defaults: as `build`'s -- where the preferences and the
    ///   side-cars this file carries are written.
    /// - Parameter heartRates: where the file's heart rates are written, and
    ///   only when it carries some.
    static func restore(context: ModelContext, from data: Data,
                        defaults: UserDefaults = .standard,
                        heartRates: WorkoutHeartRateStore = .shared) -> RestoreResult {
        guard
            let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            root["app"] as? String == app,
            let payload = root["data"] as? [String: Any]
        else {
            return RestoreResult(added: 0, ok: false, problem: String(localized: "That file isn't a LIFT backup."))

        }

        let ext = root["ext"] as? [String: Any] ?? [:]
        let ios = ext["ios"] as? [String: Any] ?? [:]
        let iosFood = ios["food"] as? [String: Any] ?? [:]
        let iosDays = ios["workouts"] as? [String: Any] ?? [:]
        let iosExercises = ios["exercises"] as? [String: Any] ?? [:]
        let iosSets = ios["sets"] as? [String: Any] ?? [:]

        var added = 0

        // Existing ids, so a restore only ever fills gaps.
        let existingFood = Set((try? context.fetch(FetchDescriptor<FoodEntry>()))?.map(\.id) ?? [])
        let existingDays = Set((try? context.fetch(FetchDescriptor<WorkoutDay>()))?.map(\.id) ?? [])

        for raw in payload["food"] as? [[String: Any]] ?? [] {
            guard let id = recordID(raw["id"]), !existingFood.contains(id) else { continue }
            let extras = iosFood[raw["id"] as? String ?? ""] as? [String: Any] ?? [:]

            // The file's figures are for one serving and `servings` multiplies
            // them (BACKUP-FORMAT `food[]`). The exception is an iPhone record
            // with no `quantity`: an older build wrote the typed amount as
            // `servings`, beside figures that were already totals.
            let stated = double(raw["servings"]).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
            let alreadyTotals = !extras.isEmpty && extras["quantity"] == nil
            var times = alreadyTotals ? 1 : stated
            var quantity = alreadyTotals ? stated : (double(extras["quantity"]) ?? 1) * stated
            var servingUnit = extras["servingUnit"] as? String ?? "serving"
            let amountGrams = double(raw["amountGrams"])

            // A drink's volume (BACKUP-FORMAT food[].amountMl): a number above
            // zero, milliliters, and never beside a weight -- if both are
            // there the weight is the amount and this is ignored. Its figures
            // are the totals for that volume, so `servings` (1) is not a
            // count of anything. This phone's own typed amount is kept when
            // it says the same volume; otherwise the milliliters are it.
            if amountGrams == nil, let ml = double(raw["amountMl"]), ml.isFinite, ml > 0 {
                (quantity, servingUnit) = DrinkAmount.restoredAmount(
                    amountMl: ml,
                    quantity: alreadyTotals ? 0 : (double(extras["quantity"]) ?? 0),
                    servingUnit: servingUnit)
                // Totals for that volume, whatever `servings` says.
                times = 1
            }

            let entry = FoodEntry(
                foodRefID: extras["foodRefID"] as? String ?? "",
                name: raw["name"] as? String ?? "",
                brand: extras["brand"] as? String,
                quantity: quantity,
                servingUnit: servingUnit,
                servingGrams: double(extras["servingGrams"]),
                amountGrams: amountGrams,
                nutrition: NutritionFacts(
                    calories: double(raw["calories"]) ?? 0,
                    proteinG: double(raw["proteinG"]) ?? 0,
                    carbsG: double(raw["carbsG"]) ?? 0,
                    fatG: double(raw["fatG"]) ?? 0,
                    fiberG: double(raw["fiberG"]),
                    // The common field first; an iPhone file written before it
                    // existed carried sugar and sodium only under ext.ios.
                    sugarG: double(raw["sugarG"]) ?? double(extras["sugarG"]),
                    sodiumMg: double(raw["sodiumMg"]) ?? double(extras["sodiumMg"]),
                    saturatedFatG: double(raw["saturatedFatG"])
                ).scaled(by: times),
                mealType: MealType(rawValue: (raw["meal"] as? String ?? "snack").lowercased()) ?? .snack,
                loggedAt: date(raw["loggedAt"]) ?? .now
            )
            entry.id = id
            // The init derives dayKey from loggedAt; the file's own value wins,
            // so a day logged either side of midnight stays where it was put.
            if let dayKey = raw["date"] as? String, !dayKey.isEmpty { entry.dayKey = dayKey }
            entry.healthKitUUID = uuid(extras["healthKitUUID"])
            context.insert(entry)
            added += 1
        }

        // Heart rate for the days and sets this restore adds, and only those:
        // a day already on this phone is left alone, so are its figures.
        var restoredRates = WorkoutHeartRates()

        for raw in payload["workouts"] as? [[String: Any]] ?? [] {
            guard let id = recordID(raw["id"]), !existingDays.contains(id) else { continue }
            let extras = iosDays[raw["id"] as? String ?? ""] as? [String: Any] ?? [:]
            // This build's own list wins when there is one: it is the only
            // shape that says two sessions apart. Otherwise the common pair
            // on the record -- LIFT for Android's, or this build's for a day
            // of one session -- is that day's one session, either half on its
            // own, junk or zero absent. It carries no session id, so the
            // day's own id stands in for one.
            var listed = false
            for case let session as [String: Any] in extras["heartRate"] as? [Any] ?? [] {
                guard let sessionID = uuid(session["sessionId"]) else { continue }
                let pair = WorkoutHeartRates.Session(sessionID: sessionID,
                                                     averageBpm: finite(session["averageBpm"]),
                                                     maxBpm: finite(session["maxBpm"]))
                restoredRates.setSession(pair, sessionID: sessionID, on: id)
                listed = listed || !restoredRates.sessions(on: id).isEmpty
            }
            if !listed {
                let pair = WorkoutHeartRates.Session(sessionID: id,
                                                     averageBpm: wholeBpm(raw["averageBpm"]).map(Double.init),
                                                     maxBpm: wholeBpm(raw["maxBpm"]).map(Double.init))
                restoredRates.setSession(pair, sessionID: id, on: id)
            }

            let day = WorkoutDay(
                date: date(raw["startedAt"]) ?? .now,
                name: raw["name"] as? String ?? "",
                focus: TrainingFocus(rawValue: extras["focus"] as? String ?? "") ?? .bodybuilding
            )
            day.id = id
            if let dayKey = raw["date"] as? String, !dayKey.isEmpty { day.dayKey = dayKey }
            day.liveStartedAt = date(extras["liveStartedAt"])
            day.liveEndedAt = date(extras["liveEndedAt"])
            day.healthKitUUID = uuid(extras["healthKitUUID"])
            context.insert(day)

            for (index, rawExercise) in (raw["exercises"] as? [[String: Any]] ?? []).enumerated() {
                let exExtras = iosExercises[rawExercise["id"] as? String ?? ""] as? [String: Any] ?? [:]
                let exercise = ExerciseEntry(
                    exerciseRefID: exExtras["exerciseRefID"] as? String ?? "",
                    name: rawExercise["name"] as? String ?? "",
                    orderIndex: exExtras["orderIndex"] as? Int ?? index,
                    primaryMuscle: exExtras["primaryMuscle"] as? String,
                    equipment: (rawExercise["equipment"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                )
                exercise.id = uuid(rawExercise["id"]) ?? UUID()
                exercise.day = day
                context.insert(exercise)

                for (setIndex, rawSet) in (rawExercise["sets"] as? [[String: Any]] ?? []).enumerated() {
                    let setExtras = iosSets[rawSet["id"] as? String ?? ""] as? [String: Any] ?? [:]
                    let set = SetEntry(
                        orderIndex: setExtras["orderIndex"] as? Int ?? setIndex,
                        weightKg: (double(rawSet["weightLb"]) ?? 0) / lbPerKg,
                        reps: rawSet["reps"] as? Int ?? 0,
                        rpe: double(rawSet["rpe"]),
                        isWarmup: warmup(common: rawSet, extras: setExtras),
                        side: SetSide.fromBackup(rawSet["side"])
                    )
                    set.id = uuid(rawSet["id"]) ?? UUID()
                    set.completedAt = date(setExtras["completedAt"])
                    restoredRates.setMaxBpm(wholeBpm(rawSet["maxBpm"]), for: set.id)
                    set.exercise = exercise
                    context.insert(set)
                }
            }
            added += 1
        }

        // Written once, and only when the file said something: a file from
        // before heart rate per set, or with no watch sessions, touches no file.
        if !restoredRates.isEmpty {
            heartRates.update { rates in
                for (key, bpm) in restoredRates.sets {
                    if let setID = UUID(uuidString: key) { rates.setMaxBpm(bpm, for: setID) }
                }
                for (key, sessions) in restoredRates.days {
                    guard let dayID = UUID(uuidString: key) else { continue }
                    for session in sessions {
                        rates.setSession(session, sessionID: session.sessionID, on: dayID)
                    }
                }
            }
        }

        // Bodyweight prefers the richer ios record and falls back to the flat map.
        let existingMeasurements = Set((try? context.fetch(FetchDescriptor<BodyMeasurement>()))?.map(\.dayKey) ?? [])
        if let records = ios["measurements"] as? [[String: Any]] {
            for raw in records {
                let dayKey = raw["dayKey"] as? String ?? ""
                guard !dayKey.isEmpty, !existingMeasurements.contains(dayKey) else { continue }
                let measurement = BodyMeasurement(
                    recordedAt: date(raw["recordedAt"]) ?? .now,
                    weightKg: double(raw["weightKg"]),
                    bodyFatPercent: double(raw["bodyFatPercent"])
                )
                measurement.id = uuid(raw["id"]) ?? UUID()
                measurement.dayKey = dayKey
                measurement.healthKitUUID = uuid(raw["healthKitUUID"])
                context.insert(measurement)
                added += 1
            }
        } else if let weights = payload["weights"] as? [String: Any] {
            for (dayKey, value) in weights where !existingMeasurements.contains(dayKey) {
                guard let lb = double(value) else { continue }
                let measurement = BodyMeasurement(weightKg: lb / lbPerKg)
                measurement.dayKey = dayKey
                context.insert(measurement)
                added += 1
            }
        }

        added += restoreTape(payload["tape"], context: context)

        // Recipes, then the plan, so a meal whose recipe arrives in this same
        // file can find it.
        let iosRecipes = ios["recipes"] as? [String: Any] ?? [:]
        let iosPlan = ios["plan"] as? [String: Any] ?? [:]
        var recipesByID = Dictionary(
            ((try? context.fetch(FetchDescriptor<Recipe>())) ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })

        // Tags are the one field merged into a recipe this phone already has:
        // its own first, then the file's not already there ignoring case.
        // Nothing is ever removed, and a file from before tags changes nothing.
        let tagStore = RecipeTagStore(defaults: defaults)
        for raw in payload["recipes"] as? [[String: Any]] ?? [] {
            guard let id = recordID(raw["id"]) else { continue }
            let incomingTags = RecipeTags.lenient(raw["tags"])
            if !incomingTags.isEmpty {
                tagStore.set(RecipeTags.union(local: tagStore.tags(for: id), incoming: incomingTags), for: id)
            }
            guard recipesByID[id] == nil else { continue }
            let extras = iosRecipes[raw["id"] as? String ?? ""] as? [String: Any] ?? [:]
            let nutrition = raw["nutritionPerServing"] as? [String: Any]

            let recipe = Recipe(
                name: raw["name"] as? String ?? "",
                servings: double(raw["servings"]) ?? 1,
                steps: raw["steps"] as? [String] ?? [],
                sourceURL: (raw["sourceUrl"] as? String).flatMap(URL.init(string:)),
                sourceAuthor: raw["sourceAuthor"] as? String,
                nutritionPerServing: facts(nutrition, sugar: extras["sugarG"], sodium: extras["sodiumMg"]),
                nutritionIsEstimated: nutrition?["estimated"] as? Bool ?? false,
                sourceTranscript: raw["sourceTranscript"] as? String,
                createdAt: date(raw["importedAt"]) ?? .now
            )
            recipe.id = id
            recipe.totalWeightGrams = double(raw["totalWeightGrams"]).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            recipe.prepMinutes = raw["prepMinutes"] as? Int
            recipe.cookMinutes = raw["cookMinutes"] as? Int
            context.insert(recipe)

            // Reparsed from rawText, which is the contract: every client runs the
            // same parser. Only the fields the parser does not own come from the
            // file, so a cached quantity cannot outlive a line that no longer
            // parses to it.
            let foodRefs = extras["ingredientFoodRefIDs"] as? [String: Any] ?? [:]
            for (index, rawLine) in (raw["ingredients"] as? [Any] ?? []).enumerated() {
                let line = rawLine as? [String: Any]
                let text = (rawLine as? String) ?? (line?["rawText"] as? String) ?? ""
                let ingredient = IngredientParser.parse(text, sortOrder: index)
                ingredient.isOptional = line?["optional"] as? Bool ?? false
                ingredient.note = line?["note"] as? String
                ingredient.foodRefID = foodRefs[String(index)] as? String
                ingredient.recipe = recipe
                context.insert(ingredient)
            }
            recipesByID[id] = recipe
            added += 1
        }

        let existingMeals = Set((try? context.fetch(FetchDescriptor<PlannedMeal>()))?.map(\.id) ?? [])
        var restoredPlanMeals = PlanMeals.load(from: defaults)
        var restoredPlanMealsChanged = false
        for raw in payload["plan"] as? [[String: Any]] ?? [] {
            guard let id = recordID(raw["id"]), !existingMeals.contains(id) else { continue }
            // A meal whose recipe is in neither the file nor this phone would be
            // a meal with nothing behind it.
            guard let recipeID = recordID(raw["recipeId"]), let recipe = recipesByID[recipeID] else { continue }
            let extras = iosPlan[raw["id"] as? String ?? ""] as? [String: Any] ?? [:]
            let dayKey = raw["date"] as? String ?? ""

            let meal = PlannedMeal(
                recipe: recipe,
                mealType: MealType(rawValue: (raw["meal"] as? String ?? "dinner").lowercased()) ?? .dinner,
                plannedFor: date(extras["plannedFor"]) ?? DayKey.date(from: dayKey) ?? .now,
                servings: double(raw["servings"]) ?? 1,
                amountGrams: double(raw["amountGrams"]).flatMap { $0 > 0 ? $0 : nil }
            )
            meal.id = id
            if !dayKey.isEmpty { meal.dayKey = dayKey }
            // The file's snapshot is history: what the recipe said when the meal
            // was planned. The init copied today's recipe, which may since have
            // been edited, so the file wins -- including when it has no snapshot.
            meal.recipeName = raw["recipeName"] as? String ?? recipe.name
            meal.snapshotNutrition = facts(raw["snapshotNutrition"] as? [String: Any])
            meal.snapshotNutritionPerGram = facts(raw["snapshotNutritionPerGram"] as? [String: Any])
            meal.loggedFoodEntryID = recordID(raw["loggedFoodEntryId"])
            context.insert(meal)
            // Read leniently, as every optional field in this file is: a string
            // is the coach's name, anything else truthy is a coach who named
            // nobody, and an absent or false `fromCoach` is a meal the lifter
            // placed themselves -- which is what every file written before this
            // says about every meal in it.
            if let mark = raw["fromCoach"], !(mark is NSNull), (mark as? Bool) != false {
                let named = (mark as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                restoredPlanMeals.book(meal.id, coach: (named?.isEmpty ?? true) ? nil : named)
                restoredPlanMealsChanged = true
            }
            added += 1
        }
        // Written once the meals are in, and only when the file said something:
        // a file with no coach meals in it must not touch what this phone knows.
        if restoredPlanMealsChanged { restoredPlanMeals.save(to: defaults) }

        added += restoreOutdoor(payload["outdoor"], iosExtras: ios["outdoor"] as? [String: Any] ?? [:], context: context)
        added += restoreRememberedFoods(payload["rememberedBarcodes"], context: context)
        added += restoreShopping(items: payload["shoppingItems"], notes: payload["shoppingNotes"], context: context)
        // Before the foreign sections are gathered below, so a copy an earlier
        // build preserved is stored, not carried forward again.
        absorbPreservedOutdoor(context: context)

        // A data section this app does not store -- web's `steps` and `profile`,
        // Android's `routines`, anything a newer client adds -- is kept and
        // written back out, exactly like ext. Without it, restoring an Android
        // backup here and saving again silently dropped every routine.
        // A held copy of a section in `droppedHeldSections` is dropped, not kept.
        var foreignData = retainedHeldData(storedForeignData())
        for (section, value) in payload where !storedSections.contains(section) && !neverBackedUp.contains(section) {
            foreignData[section] = value
        }
        if foreignData.isEmpty {
            UserDefaults.standard.removeObject(forKey: foreignDataKey)
        } else if let encoded = try? JSONSerialization.data(withJSONObject: foreignData) {
            UserDefaults.standard.set(encoded, forKey: foreignDataKey)
        }

        // Single values only fill a gap, same rule as the records: restoring an
        // old file must not overwrite something already set up on this phone.
        if let coach = payload["coach"] as? [String: Any] {
            if CoachShare.Settings.email.isEmpty,
               let email = coach["email"] as? String { CoachShare.Settings.email = email }
            if CoachShare.Settings.lifterName.isEmpty,
               let you = coach["you"] as? String { CoachShare.Settings.lifterName = you }
            // Carries the lifter's identity across so their coach still sees the
            // same person — but never renumbers a phone that already has an id.
            let idKey = "coachLifterID"
            if (defaults.string(forKey: idKey) ?? "").isEmpty,
               let id = coach["id"] as? String, !id.isEmpty {
                defaults.set(id, forKey: idKey)
            }
        }

        if !defaults.bool(forKey: "goalIsSet"), let goal = payload["goal"] as? [String: Any] {
            defaults.set(double(goal["calories"]) ?? 0, forKey: "goalCalories")
            defaults.set(double(goal["proteinG"]) ?? 0, forKey: "goalProtein")
            defaults.set(double(goal["fatG"]) ?? 0, forKey: "goalFat")
            defaults.set(double(goal["carbsG"]) ?? 0, forKey: "goalCarbs")
            defaults.set(double(goal["fiberG"]) ?? 0, forKey: "goalFiber")
            defaults.set(true, forKey: "goalIsSet")
        }

        // Keep the parts of the file this app cannot read, so the next save
        // hands them back rather than dropping what an Android phone recorded.
        var foreign = ext
        foreign.removeValue(forKey: "ios")
        if foreign.isEmpty {
            UserDefaults.standard.removeObject(forKey: foreignExtKey)
        } else if let encoded = try? JSONSerialization.data(withJSONObject: foreign) {
            UserDefaults.standard.set(encoded, forKey: foreignExtKey)
        }

        try? context.save()
        return RestoreResult(added: added, ok: true, problem: nil)
    }

    static let foreignExtKey = "backupForeignExt"
    static let foreignDataKey = "backupForeignData"

    /// Sections this app writes from its own data. Anything else a file's `data`
    /// carries is preserved rather than dropped. See BACKUP-FORMAT.md, "Unknown
    /// sections".
    static let storedSections: Set<String> = [
        "food", "workouts", "weights", "coach", "goal", "settings", "recipes", "plan", "outdoor",
        "rememberedBarcodes", "shoppingItems", "shoppingNotes", "tape"
    ]

    /// Sections whose held foreign copy is dropped rather than carried: `build`
    /// never writes one, and `restore` removes it from the stash it writes back.
    ///
    /// Only `rememberedBarcodes`. A build before this app stored remembered
    /// foods held a file's copy as foreign data, and `build` would write that
    /// copy in place of the store's own whenever the store had none -- a backup
    /// carrying foods this phone does not hold. `build` now writes the section
    /// from the store and `restoreRememberedFoods` merges it in, so the held
    /// copy is dropped rather than absorbed. `outdoor` is not here
    /// and must never be: `absorbPreservedOutdoor` removes its held copy only
    /// once the store has saved it, and a restore after a failed save keeps it
    /// for the next try.
    ///
    /// `shoppingItems` and `shoppingNotes` for the same reason: a build before
    /// V12 held a file's copy as foreign data, and it must never be written
    /// out in place of the list this phone now keeps.
    ///
    /// `tape` too: a build before V13 held a file's copy as foreign data, and
    /// `build` now writes the section from the store.
    static let droppedHeldSections: Set<String> = ["rememberedBarcodes", "shoppingItems", "shoppingNotes", "tape"]

    /// The held foreign sections a restore keeps: all but `droppedHeldSections`.
    static func retainedHeldData(_ held: [String: Any]) -> [String: Any] {
        held.filter { !droppedHeldSections.contains($0.key) }
    }

    /// Never written and never preserved, by the format: ticks mark one week's
    /// shop, and restoring last month's would show this week's list as bought.
    static let neverBackedUp: Set<String> = ["shopping"]

    /// Sections a previous restore held on to because this app does not store them.
    static func storedForeignData() -> [String: Any] {
        guard
            let raw = UserDefaults.standard.data(forKey: foreignDataKey),
            let decoded = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        else { return [:] }
        return decoded
    }

    /// What a previous restore held on to from another platform.
    static func storedForeignExt() -> [String: Any] {
        guard
            let raw = UserDefaults.standard.data(forKey: foreignExtKey),
            let decoded = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        else { return [:] }
        return decoded
    }

    /// Any `ext` block belonging to another platform, so the next save can put
    /// it back rather than dropping what an Android phone recorded.
    static func foreignExt(in data: Data) -> [String: Any] {
        guard
            let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            var ext = root["ext"] as? [String: Any]
        else { return [:] }
        ext.removeValue(forKey: "ios")
        return ext
    }

    // MARK: - Outdoor

    /// Adds the finished activities in a file's `outdoor` section that this
    /// phone does not already have, by the rules of LIFT web's `fromBackup` and
    /// `addMissing`: an id, a start and an end are required, an unknown type is
    /// skipped, and ids compare without regard to case (`recordID` parses both
    /// spellings of a UUID to one value, and derives a stable one for any other
    /// id, so restoring a file twice adds nothing the second time).
    ///
    /// Never marks an activity as exported to Health: `healthKitUUID` stays nil.
    /// Whether it was exported on the phone that wrote the file says nothing
    /// about the Health store on this one.
    @discardableResult
    static func restoreOutdoor(_ section: Any?, iosExtras: [String: Any] = [:], context: ModelContext) -> Int {
        guard let records = section as? [[String: Any]], !records.isEmpty else { return 0 }
        var known = Set((try? context.fetch(FetchDescriptor<OutdoorActivity>()))?.map(\.id) ?? [])
        var added = 0

        for raw in records {
            guard
                let id = recordID(raw["id"]), !known.contains(id),
                let type = OutdoorActivityType(rawValue: (raw["activityType"] as? String ?? "").lowercased()),
                let startedAt = dateMs(finite(raw["startedAtEpochMs"])),
                let endedAt = dateMs(finite(raw["endedAtEpochMs"]))
            else { continue }

            let points = (raw["routePoints"] as? [[String: Any]] ?? []).compactMap { point -> RoutePoint? in
                guard let latitude = finite(point["latitude"]), let longitude = finite(point["longitude"]) else { return nil }
                let horizontal = finite(point["horizontalAccuracyMeters"]) ?? 0
                let altitude = finite(point["altitudeMeters"])
                return RoutePoint(
                    latitude: latitude,
                    longitude: longitude,
                    altitudeMeters: altitude ?? 0,
                    recordedAt: dateMs(finite(point["recordedAtEpochMs"])) ?? startedAt,
                    horizontalAccuracyMeters: horizontal,
                    // No altitude is CoreLocation's negative vertical accuracy.
                    // The file carries none for a real altitude either, so the
                    // horizontal figure stands in: GPS height is rarely better
                    // than GPS position, and a zero would claim a perfect fix.
                    verticalAccuracyMeters: altitude == nil ? -1 : horizontal
                )
            }

            let activity = OutdoorActivity(activityType: type, startedAt: startedAt)
            activity.id = id
            activity.endedAt = endedAt
            activity.routePoints = points
            activity.distanceMeters = finite(raw["distanceMeters"]) ?? OutdoorActivityMath.totalDistanceMeters(points)
            activity.elevationGainMeters = finite(raw["elevationGainMeters"])
                ?? OutdoorActivityMath.elevationGainMeters(points.filter { $0.verticalAccuracyMeters >= 0 })
            let extras = iosExtras[raw["id"] as? String ?? ""] as? [String: Any] ?? [:]
            activity.activeCalories = finite(extras["activeCalories"])
            // Whole bpm or nothing: 141.5, a string or a boolean is no figure.
            activity.averageBpm = wholeBpm(raw["averageBpm"])
            activity.maxBpm = wholeBpm(raw["maxBpm"])
            activity.heartRateSource = (raw["heartRateSource"] as? String)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
            context.insert(activity)
            known.insert(id)
            added += 1
        }
        return added
    }

    /// Stores an `outdoor` section an earlier build kept as foreign data.
    ///
    /// Before this app wrote outdoor activities, a restored `outdoor` section
    /// was preserved untouched in `foreignDataKey` and written back out on every
    /// save. Now that `outdoor` is a stored section, `build` writes it from the
    /// store and that copy would never be written again -- so it is moved into
    /// the store instead, the first time either a save or a restore runs. Doing
    /// it at save as well as at restore matters: someone who never restores
    /// again would otherwise lose it at their next save. It is idempotent, and
    /// the preserved copy is only removed once the store has saved it.
    static func absorbPreservedOutdoor(context: ModelContext) {
        var foreign = storedForeignData()
        guard let section = foreign["outdoor"] else { return }
        restoreOutdoor(section, context: context)
        do { try context.save() } catch { return }
        foreign.removeValue(forKey: "outdoor")
        if foreign.isEmpty {
            UserDefaults.standard.removeObject(forKey: foreignDataKey)
        } else if let encoded = try? JSONSerialization.data(withJSONObject: foreign) {
            UserDefaults.standard.set(encoded, forKey: foreignDataKey)
        }
    }

    // MARK: - Remembered foods

    /// Merges a file's `rememberedBarcodes[]` (BACKUP-FORMAT.md; the shape is
    /// `build`'s) into the store, by code, newest `updatedAt` winning: an older
    /// backup must never overwrite a correction made since, and an equal one
    /// changes nothing. A file without the section changes nothing.
    ///
    /// A code is read through `Barcode.read` (see `backupCode`), so one written as
    /// scanned ("0036000291452") is stored under, and meets, its normalised
    /// spelling; a code that fails the check digit is skipped. So is a row
    /// without a name and the four macros, or with one of them negative; a
    /// negative optional nutrient is unknown. An optional nutrient, brand or
    /// serving the row omits is nil -- on an update too, since the newer row
    /// is the whole food. Epoch ms are read as an integer or a double, and an
    /// impossible one as missing (`epochDate`): a bad `updatedAt` is oldest, a
    /// bad `rememberedAt` falls back to `updatedAt`. Fetches
    /// before writing: `code` is unique, and inserting a second object with it
    /// would replace the first rather than merge.
    ///
    /// Returns how many foods were added or updated. Does not save; `restore`
    /// does, once.
    @discardableResult
    static func restoreRememberedFoods(_ section: Any?, context: ModelContext) -> Int {
        guard let rows = section as? [Any] else { return 0 }
        var changed = 0
        for case let row as [String: Any] in rows {
            guard
                let rawCode = row["code"] as? String, let code = backupCode(rawCode),
                let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                let p = row["per100g"] as? [String: Any],
                let calories = amount(p["calories"]), let protein = amount(p["proteinG"]),
                let carbs = amount(p["carbsG"]), let fat = amount(p["fatG"])
            else { continue }
            let updatedAt = epochDate(row["updatedAt"]) ?? Date(timeIntervalSince1970: 0)
            let per100g = NutritionFacts(calories: calories, proteinG: protein, carbsG: carbs, fatG: fat,
                                         fiberG: amount(p["fiberG"]), sugarG: amount(p["sugarG"]),
                                         sodiumMg: amount(p["sodiumMg"]), saturatedFatG: amount(p["saturatedFatG"]))
            let brand = ((row["brand"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
                .flatMap { $0.isEmpty ? nil : $0 }
            let servingGrams = number(row["servingGrams"]).flatMap { $0 > 0 ? $0 : nil }

            // Bound first: `#Predicate` captures values, not a key path into `code`.
            let normalised = code.normalised
            var descriptor = FetchDescriptor<RememberedFood>(predicate: #Predicate { $0.code == normalised })
            descriptor.fetchLimit = 1
            if let existing = try? context.fetch(descriptor).first {
                // In whole milliseconds, the file's own precision: the store
                // keeps sub-millisecond dates, and restoring this phone's own
                // backup must not count an unchanged food as a correction.
                guard epochMs(updatedAt) > epochMs(existing.updatedAt) else { continue }
                existing.name = name
                existing.brand = brand
                existing.per100g = per100g
                existing.servingGrams = servingGrams
                existing.updatedAt = updatedAt
            } else {
                let rememberedAt = epochDate(row["rememberedAt"]) ?? updatedAt
                context.insert(RememberedFood(code: normalised, name: name, brand: brand, per100g: per100g,
                                              servingGrams: servingGrams,
                                              rememberedAt: rememberedAt, updatedAt: updatedAt))
            }
            changed += 1
        }
        return changed
    }

    // MARK: - Shopping list

    /// Merges a file's `shoppingItems[]` and `shoppingNotes[]` into the store
    /// by `ShoppingBackup`'s rules: an item by id and a note by key, what this
    /// phone already holds winning, and nothing ever deleted. A file without
    /// either section changes nothing.
    ///
    /// Returns how many items and notes were added. Does not save; `restore`
    /// does, once.
    @discardableResult
    static func restoreShopping(items itemsSection: Any?, notes notesSection: Any?,
                                context: ModelContext, now: Date = .now) -> Int {
        var added = 0
        let incomingItems = ShoppingBackup.items(in: itemsSection, now: now)
        if !incomingItems.isEmpty {
            let existing = Set((try? context.fetch(FetchDescriptor<AddedShoppingItem>()))?.map(\.id) ?? [])
            for item in ShoppingBackup.itemsToAdd(incomingItems, existing: existing) {
                context.insert(AddedShoppingItem(id: item.id, text: item.text, note: item.note, addedAt: item.addedAt))
                added += 1
            }
        }
        let incomingNotes = ShoppingBackup.notes(in: notesSection)
        if !incomingNotes.isEmpty {
            let existing = Set((try? context.fetch(FetchDescriptor<ShoppingNote>()))?.map(\.itemKey) ?? [])
            for note in ShoppingBackup.notesToAdd(incomingNotes, existing: existing) {
                context.insert(ShoppingNote(itemKey: note.key, text: note.text))
                added += 1
            }
        }
        return added
    }

    /// A nutrient amount: a number, and not below zero. A negative one is no
    /// amount anyone means, so a required macro that is negative refuses the
    /// row and an optional one reads as unknown, as the form treats one typed.
    private static func amount(_ value: Any?) -> Double? {
        number(value).flatMap { $0 >= 0 ? $0 : nil }
    }

    /// A file's `code`, normalised. The file holds codes already normalised,
    /// and normalising strips leading zeros ("36000291452" is 11 digits), which
    /// `Barcode.read` would refuse as no barcode length. Leading zeros do not
    /// change the GS1 check sum, so an all-digit code is padded back to 14
    /// before reading: the inverse of the strip, with the check digit still
    /// checked. A code written as scanned reads as it is.
    private static func backupCode(_ raw: String) -> Barcode? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let padded = !trimmed.isEmpty && trimmed.count < 14 && trimmed.allSatisfy { $0.isASCII && $0.isNumber }
            ? String(repeating: "0", count: 14 - trimmed.count) + trimmed
            : trimmed
        guard case .success(let code) = Barcode.read(padded) else { return nil }
        return code
    }

    /// An epoch-ms date, or nil for one that is absent or impossible: past
    /// JavaScript's last date (8.64e15 ms either side of 1970), or not finite.
    /// Read as missing, so a corrupt file can neither trap `epochMs`'s `Int`
    /// conversion here or at the next `build`, nor win a newest-wins merge.
    private static func epochDate(_ value: Any?) -> Date? {
        guard let ms = number(value), abs(ms) <= 8.64e15 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    /// A number, read strictly: `finite`, so a JSON boolean or a string is not
    /// one (`"fiberG": true` is unknown, never 1 g), and NaN or infinity, which
    /// JSONSerialization could not write back out, is not one either.
    /// A session's average or max as the common record writes it: whole
    /// bpm, halves away from zero, and nothing that is not above zero.
    private static func roundedBpm(_ bpm: Double) -> Int? {
        guard bpm.isFinite else { return nil }
        let whole = bpm.rounded(.toNearestOrAwayFromZero)
        return whole > 0 && whole < Double(Int.max) ? Int(whole) : nil
    }

    /// A heart rate as a file may spell it: a positive whole number, or
    /// nothing. 142.0 is 142; 141.5, 0, a string or a boolean is no figure.
    private static func wholeBpm(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double > 0, double == double.rounded(), double < Double(Int.max) else { return nil }
        return Int(double)
    }

    private static func number(_ value: Any?) -> Double? {
        finite(value)
    }

    // MARK: - Tape and warm-ups

    /// `data.tape`: each day's readings, newest per site, in inches. Nil when
    /// there are none.
    static func tapeSection(_ rows: [TapeMeasurement]) -> [String: [String: Double]]? {
        var tape: [String: [String: Double]] = [:]
        for row in rows.sorted(by: { $0.recordedAt < $1.recordedAt }) {
            guard let site = row.tapeSite, row.centimeters.isFinite, row.centimeters > 0 else { continue }
            let inches = TapeSite.inches(centimeters: row.centimeters)
            guard inches > 0 else { continue }
            tape[row.dayKey, default: [:]][site.rawValue] = inches
        }
        return tape.isEmpty ? nil : tape
    }

    /// Restores `data.tape` additively by (day, site): a reading already on
    /// this phone wins. Junk is skipped, never fatal -- a day key that is not
    /// `YYYY-MM-DD`, a day that is not an object, a site this build does not
    /// know, a value that is not a finite number above 0. Returns how many
    /// readings were added.
    static func restoreTape(_ section: Any?, context: ModelContext) -> Int {
        guard let days = section as? [String: Any] else { return 0 }
        let existing = Set(((try? context.fetch(FetchDescriptor<TapeMeasurement>())) ?? [])
            .map { "\($0.dayKey)|\($0.site)" })
        var added = 0
        for (dayKey, raw) in days {
            guard dayKey.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
                  let date = DayKey.date(from: dayKey),
                  let sites = raw as? [String: Any] else { continue }
            for (name, value) in sites {
                guard let site = TapeSite(rawValue: name), let inches = finite(value), inches > 0,
                      !existing.contains("\(dayKey)|\(site.rawValue)") else { continue }
                let row = TapeMeasurement(site: site, centimeters: TapeSite.centimeters(inches: inches),
                                          recordedAt: date.addingTimeInterval(12 * 3600))
                row.dayKey = dayKey
                context.insert(row)
                added += 1
            }
        }
        return added
    }

    /// A set's warm-up flag: the common `isWarmup`, which only `true` sets,
    /// and the ext.ios copy when the common field is missing (a file from
    /// before every build wrote it). Anything but `true` is a working set.
    static func warmup(common: [String: Any], extras: [String: Any]) -> Bool {
        if let value = common["isWarmup"] { return isTrue(value) }
        return extras["isWarmup"].map(isTrue) ?? false
    }

    /// JSON `true` and nothing else: `1` is not a warm-up flag.
    private static func isTrue(_ value: Any) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }

    // MARK: - Small conversions

    private static func epochMs(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 * 1000).rounded())
    }

    /// A number, and only a finite one -- `Number.isFinite` in outdoor.js.
    /// `NSNull` and strings are not numbers here.
    private static func finite(_ value: Any?) -> Double? {
        // JSONSerialization hands back true/false as NSNumber too.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let d = number.doubleValue
        return d.isFinite ? d : nil
    }

    private static func uuid(_ value: Any?) -> UUID? {
        (value as? String).flatMap(UUID.init(uuidString:))
    }

    /// A record's id as this app stores it: the UUID when it is one, and a stable
    /// UUID derived from the string when it is not.
    ///
    /// The browser falls back to a non-UUID id where `crypto.randomUUID` is
    /// unavailable, and this used to skip any such record outright -- a food
    /// entry lost, or, for a recipe, every planned meal pointing at it orphaned.
    /// Stable, so restoring the same file twice recognises what it already has,
    /// and so a planned meal's `recipeId` derives to the same UUID as its recipe.
    /// Case is irrelevant here: two spellings of one UUID parse to one value.
    static func recordID(_ value: Any?) -> UUID? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        if let real = UUID(uuidString: text) { return real }
        // FNV-1a over the bytes, spread across 128 bits. Not cryptographic; it
        // only needs to be deterministic and to separate distinct strings.
        var high: UInt64 = 0xcbf29ce484222325
        var low: UInt64 = 0x84222325cbf29ce4
        for byte in text.utf8 {
            high = (high ^ UInt64(byte)) &* 0x100000001b3
            low = (low &* 0x100000001b3) ^ UInt64(byte)
        }
        var bytes = withUnsafeBytes(of: high.bigEndian, Array.init)
        bytes += withUnsafeBytes(of: low.bigEndian, Array.init)
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5],
                           bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// Macros in the file's shape, saturated fat, sugar and sodium included.
    private static func nutritionRecord(_ facts: NutritionFacts) -> [String: Any] {
        var out: [String: Any] = [
            "calories": facts.calories,
            "proteinG": facts.proteinG,
            "carbsG": facts.carbsG,
            "fatG": facts.fatG
        ]
        facts.fiberG.map { out["fiberG"] = $0 }
        addNutrientDetails(facts, to: &out)
        return out
    }

    /// `saturatedFatG`, `sugarG`, `sodiumMg` — each only when known, and only
    /// when finite, since JSONSerialization cannot write NaN.
    private static func addNutrientDetails(_ facts: NutritionFacts, to record: inout [String: Any]) {
        let values: [(String, Double?)] = [
            ("saturatedFatG", facts.saturatedFatG),
            ("sugarG", facts.sugarG),
            ("sodiumMg", facts.sodiumMg),
        ]
        for (key, value) in values {
            if let value, value.isFinite { record[key] = value }
        }
    }

    /// Macros from the file. nil when the file has none -- never zeros, which
    /// would log as a zero-calorie meal.
    ///
    /// Saturated fat, sugar and sodium are read from the common fields. `sugar`
    /// and `sodium` are an older iPhone file's ext.ios values, used only for a
    /// field the common shape does not have.
    private static func facts(_ raw: [String: Any]?, sugar: Any? = nil, sodium: Any? = nil) -> NutritionFacts? {
        guard let raw else { return nil }
        return NutritionFacts(
            calories: double(raw["calories"]) ?? 0,
            proteinG: double(raw["proteinG"]) ?? 0,
            carbsG: double(raw["carbsG"]) ?? 0,
            fatG: double(raw["fatG"]) ?? 0,
            fiberG: double(raw["fiberG"]),
            sugarG: double(raw["sugarG"]) ?? double(sugar),
            sodiumMg: double(raw["sodiumMg"]) ?? double(sodium),
            saturatedFatG: double(raw["saturatedFatG"])
        )
    }

    private static func double(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private static func dateMs(_ value: Double?) -> Date? {
        value.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    private static func date(_ value: Any?) -> Date? {
        guard let millis = double(value) else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }

    static func todayKey() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}
