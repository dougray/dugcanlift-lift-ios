#!/bin/bash
# USDA's branded foods, the barcode database LIFT bundles. It is in no git
# repository: Resources/branded-foods.json is dugcanlift-kit's manifest, copied
# verbatim, and names a release asset of the kit with both its hashes.
#
#   branded-foods.sh fetch    download (or reuse the cache), check the gzip's
#                             hash, unpack, check the database's hash. Run by
#                             `make foods`. The only network use here, and it
#                             is a build step: the app asks nothing of anyone.
#   branded-foods.sh verify   check the unpacked database against the manifest.
#                             Run by the Xcode build, so a build with no
#                             database, or an old one, fails.
#
# A new release is a new manifest copied over this one. Never edit it, and never
# edit a hash to make this pass.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
manifest="$root/Resources/branded-foods.json"
out="$root/Resources/BrandedFoods/branded-foods.db"

fail() { echo "error: $1 (manifest: Resources/branded-foods.json)" >&2; exit 1; }
field() { /usr/bin/plutil -extract "$1" raw -o - "$manifest" || fail "the manifest has no $1"; }
hash_of() { /usr/bin/shasum -a 256 "$1" | cut -d' ' -f1; }

db_sha=$(field db.sha256)

case "${1:-}" in
  verify)
    [ -f "$out" ] || fail "the barcode database is missing. Run 'make foods'"
    [ "$(hash_of "$out")" = "$db_sha" ] || fail "the barcode database does not match db.sha256. Run 'make foods'"
    ;;
  fetch)
    if [ -f "$out" ] && [ "$(hash_of "$out")" = "$db_sha" ]; then exit 0; fi
    # Cached by file name, which carries the release, and shared by every
    # checkout on this machine. CI keeps this folder between runs.
    cache="${BRANDED_FOODS_CACHE:-$HOME/Library/Caches/branded-foods}"
    gz="$cache/$(field gz.file)"
    gz_sha=$(field gz.sha256)
    mkdir -p "$cache" "$(dirname "$out")"
    if [ ! -f "$gz" ]; then
      echo "Downloading $(field gz.file) ($(field gz.bytes) bytes) from the dugcanlift-kit release..."
      curl --fail --location --silent --show-error --retry 3 -o "$gz.part" "$(field url)" \
        || fail "the barcode database could not be downloaded"
      [ "$(hash_of "$gz.part")" = "$gz_sha" ] || { rm -f "$gz.part"; fail "the download does not match gz.sha256"; }
      mv "$gz.part" "$gz"
    fi
    [ "$(hash_of "$gz")" = "$gz_sha" ] || fail "$gz does not match gz.sha256; delete it and run again"
    gunzip -c "$gz" > "$out.part" || { rm -f "$out.part"; fail "$gz could not be unpacked"; }
    [ "$(hash_of "$out.part")" = "$db_sha" ] || { rm -f "$out.part"; fail "the unpacked database does not match db.sha256"; }
    mv "$out.part" "$out"
    echo "Barcode database ready: Resources/BrandedFoods/branded-foods.db"
    ;;
  *)
    echo "usage: $0 fetch|verify" >&2; exit 2 ;;
esac
