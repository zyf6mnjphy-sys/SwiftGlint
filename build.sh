#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$root"
swift build -c release --product SwiftGlint
binary="$(swift build -c release --show-bin-path)/SwiftGlint"

destination=/Applications/SwiftGlint.app
stage="$(mktemp -d /Applications/.SwiftGlint.XXXXXXXX)"
installed=false
cleanup() {
    local result=$?
    if [[ $result -ne 0 && "$installed" == true ]]; then
        mv "$destination" "$stage/Failed.app"
    fi
    if [[ -d "$stage/Previous.app" && ! -e "$destination" ]]; then
        mv "$stage/Previous.app" "$destination"
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

app="$stage/SwiftGlint.app"
resources="$app/Contents/Resources"
support="$HOME/Library/Application Support/SwiftGlint/Dictionaries"
mkdir -p "$app/Contents/MacOS" "$resources/Dictionaries" "$support"
install -m 755 "$binary" "$app/Contents/MacOS/SwiftGlint"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"

iconset="$stage/AppIcon.iconset"
mkdir "$iconset"
swift Scripts/render-icon.swift "$iconset"
iconutil --convert icns --output "$resources/AppIcon.icns" "$iconset"

copy_dictionary() {
    local folder="$1" database="$2" source file
    local bundled="$resources/Dictionaries/$folder"
    for source in "/Applications/Glint.app/Contents/Resources" "$HOME/Library/Application Support/Glint/plugins"; do
        if [[ -f "$source/$folder/$database" ]]; then
            source="$source/$folder"
        elif [[ ! -f "$source/$database" ]]; then
            continue
        fi
        mkdir -p "$bundled"
        for file in "$database" NOTICE.txt LICENSE.txt manifest.json; do
            if [[ -f "$source/$file" ]]; then install -m 644 "$source/$file" "$bundled/$file"; fi
        done
        return
    done
    printf 'Dictionary source unavailable: %s\n' "$database" >&2
}

make_english_index() (
    cd "$1"
    # This sidecar indexes the original spelling with SQLite's English case-insensitive collation.
    sqlite3 -bail english_index.sqlite3 <<'SQL'
ATTACH 'file:ecdict_rank.sqlite3?mode=ro' AS upstream;
BEGIN;
CREATE TABLE english_index (
    english TEXT NOT NULL,
    term TEXT NOT NULL,
    PRIMARY KEY (english COLLATE NOCASE, term, english COLLATE BINARY)
) WITHOUT ROWID;
INSERT INTO english_index SELECT english, term FROM upstream.ranks;
CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
INSERT INTO metadata SELECT key, value FROM upstream.metadata WHERE key IN ('source_checksum', 'schema');
COMMIT;
SQL
)

copy_dictionary dict-cedict cedict.sqlite3
copy_dictionary dict-ecdict ecdict_rank.sqlite3
ranking="$resources/Dictionaries/dict-ecdict"
if [[ -f "$ranking/ecdict_rank.sqlite3" ]]; then
    if ! make_english_index "$ranking"; then
        rm -f "$ranking/english_index.sqlite3"
        printf 'English lookup will use the unindexed ECDICT data.\n' >&2
    fi
fi

bash ./sign-mac-app.sh "$app" "$destination" --timestamp=none

# Preserve installed support overrides and seed missing dictionaries with the signed bundle's data.
for folder in dict-cedict dict-ecdict; do
    bundled="$resources/Dictionaries/$folder"
    [[ -d "$bundled" ]] || continue
    support_folder="$support/$folder"
    if [[ ! -e "$support_folder" ]]; then
        support_stage="$(mktemp -d "$support/.dict.XXXXXXXX")"
        if ! cp -p "$bundled/"* "$support_stage/" || ! mv -n "$support_stage" "$support_folder"; then
            rm -rf "$support_stage"
            exit 1
        fi
    fi
done

if [[ -e "$destination" ]]; then mv "$destination" "$stage/Previous.app"; fi
mv "$app" "$destination"
installed=true
codesign --verify --deep --strict "$destination"
printf 'Installed %s\n' "$destination"
