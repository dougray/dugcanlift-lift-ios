# Data attribution

Lift bundles three independent reference databases. They are distributed together
but are **not merged** — each remains under its own license.

---

## branded-foods.db (barcode lookup)

### USDA FoodData Central, Branded Foods
**CC0 1.0 Universal** (public domain). Brand names remain their owners'.

> U.S. Department of Agriculture, Agricultural Research Service. FoodData
> Central, 2026. fdc.nal.usda.gov.

The release in use is the one `Resources/branded-foods.json` names; the file is
built by dugcanlift-kit and is not in this repository. A barcode, scanned or
typed, is looked up in it and in the foods you entered yourself, on the phone,
and is never sent anywhere. A food name typed into search is read against it
too (its `search` table), alongside `food.db` below, and goes nowhere either.

---

## food.db

### USDA FoodData Central
U.S. Department of Agriculture, Agricultural Research Service.
Work of the U.S. federal government — **public domain**.
https://fdc.nal.usda.gov

This is the whole of `food.db`: 7,928 foods, every row `source = 'usda'`, from
an SR Legacy and Foundation Foods extract of FoodData Central. It holds **no
Open Food Facts data**. The build script
(`Tools/build_reference.py` in dugcanlift-kit, which also writes
`exercises.db`) can read an Open Food Facts export, but none was ever supplied,
so none is in the shipped file. See `SETUP.md`.

If Open Food Facts rows are ever added (© Open Food Facts contributors,
**Open Database License (ODbL) v1.0**, https://openfoodfacts.org), `food.db`
becomes an ODbL work and this section must say so, with the adapted database
published free of charge at a stable public URL, before that build ships.

---

## exercises.db

### free-exercise-db
By yuhonas. **Public domain.**
https://github.com/yuhonas/free-exercise-db

### wger
Exercise data © wger contributors, licensed under
**Creative Commons Attribution-ShareAlike 3.0 (CC-BY-SA 3.0)**.
https://wger.de · https://creativecommons.org/licenses/by-sa/3.0/

`exercises.db` is made available under CC-BY-SA 3.0.

---

## Why separate files

ODbL and CC-BY-SA 3.0 both carry share-alike obligations, and they are not
compatible with one another. `food.db` has no ODbL data today, but the files
stay separate so that it could: merging Open Food Facts and wger data into a
single database would mean each license required the combined result be
released under itself — which cannot be satisfied simultaneously.

Distributing them as separate, independent databases makes this a **Collective
Database** rather than a **Derivative Database**, so each share-alike
obligation stays scoped to its own file.

This is why `ReferenceDatabase` opens two `DatabaseQueue`s and why no query
spans both. Do not merge these files, and do not add a table that joins food
records to exercise records.

---

## Release checklist

- [ ] Surface these notices in the app (Settings → About → Data sources)
- [x] `food.db` is USDA only (public domain): nothing to publish under ODbL.
      Do it only if Open Food Facts rows are ever added.
- [ ] Publish `exercises.db` under CC-BY-SA 3.0
- [ ] Re-publish both whenever the bundled databases are updated
- [ ] Have a lawyer confirm before App Store submission

*Not legal advice — this reflects the licenses as published by each project.*
