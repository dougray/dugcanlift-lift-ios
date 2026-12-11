# Rebuilding the reference databases

`food.db` and `exercises.db` no longer live in this repository. They ship in
LiftKit's `LiftReference` product, and so does the script that builds them:

    dugcanlift-kit/Tools/build_reference.py

This repository used to carry its own copy of that script, and the two drifted
the first time the food data changed: LiftKit 1.9.0 added saturated fat (USDA
nutrient 1258) to the kit's copy. The copy here was deleted on 2026-09-16 so
there is one script to change. Its header describes the sources and how to
rebuild. What it can read and what the shipped file holds differ: the script
also accepts an Open Food Facts export, but none was ever supplied, so the
shipped `food.db` is 7,928 USDA rows and nothing else.

The raw sources are still untracked under `data/` in this checkout (`data/` is
gitignored): `data/fdc/food.csv`, `data/fdc/food_nutrient.csv` and
`data/exercises/`. From the kit's root, with this repository checked out beside
it:

```bash
python3 Tools/build_reference.py \
    --sources ../lift-ios/data --out Sources/LiftReference/Resources
```

A new `food.db` reaches this app as a LiftKit release: tag the kit, then bump
`exactVersion` in `project.yml`. If the release changes a `@Model` type, or a
struct one stores, read `Sources/Shared/LiftSchemaVersions.swift` first.

## The barcode database

A third database, USDA's branded foods (about 47 MB), is what a barcode is
looked up in. It is in no git repository: `make foods` downloads the release
asset of dugcanlift-kit that `Resources/branded-foods.json` names (21 MB), checks
both hashes and unpacks it into `Resources/BrandedFoods/`. `make build`, `make
test`, `make run` and `make device-build` do this themselves; a build from Xcode
needs `make foods` once. The builder is `dugcanlift-kit/Tools/build_branded_foods.py`.
Its `search` table (FTS5) is what name search reads; `food.db` is searched too.

## Licensing

`food.db` is USDA FoodData Central (public domain) and only that: every row's
`source` is `usda`, and there are no Open Food Facts rows (check with
`select source, count(*) from foods group by 1`). If Open Food Facts data (ODbL,
share-alike) is ever added, see the script's header and `ATTRIBUTION.md` for
the attribution to ship with it.
