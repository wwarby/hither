#!/bin/bash
# Refreshes the String Catalogs from the strings the compiler found in the
# code: App/Localizable.xcstrings (the app's SwiftUI text and
# String(localized:)) and Core's HitherCore Localizable.xcstrings. New
# strings are added with their English text; strings no longer used are
# marked stale (and removed if never translated). Command-line builds don't
# do this by themselves, so run it after changing any user-facing wording:
#
#   scripts/sync-strings.sh          # builds Debug into scratch/DerivedData first
#   scripts/sync-strings.sh --no-build
#
# Then commit the catalogs. Core's StringCatalogTests fail if a string in
# HitherCore is missing from its catalog. New wording then needs translating:
# see scripts/translations.py.
set -euo pipefail
cd "$(dirname "$0")/.."

derived=scratch/DerivedData
if [[ "${1:-}" != "--no-build" ]]; then
    xcodegen generate --quiet
    xcodebuild -project Hither.xcodeproj -scheme Hither -configuration Debug -derivedDataPath "$derived" \
        SWIFT_EMIT_LOC_STRINGS=YES build -quiet
fi

objects=$derived/Build/Intermediates.noindex
sync() {
    local catalog=$1 dir=$2
    local files=()
    while IFS= read -r f; do files+=(--stringsdata "$f"); done < <(find "$objects" -path "*/$dir/Objects-normal/*" -name '*.stringsdata')
    [[ ${#files[@]} -gt 0 ]] || { echo "No .stringsdata under $dir: build first" >&2; exit 1; }
    xcrun xcstringstool sync "$catalog" "${files[@]}"
    echo "Synced $catalog ($(xcrun xcstringstool print "$catalog" | grep -c . ) lines)"
}
sync App/Localizable.xcstrings Hither.build
sync Core/Sources/HitherCore/Resources/Localizable.xcstrings HitherCore-t.build
