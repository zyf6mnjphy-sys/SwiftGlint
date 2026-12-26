#!/bin/bash
# Build an ad hoc Apple Silicon bundle in a fresh destination. Never install or launch it.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 || "${1:-}" != /*.app || -e "$1" || -L "$1" ]]; then
    echo "Expected a new absolute path ending in .app" >&2
    exit 2
fi
[[ "$(uname -s)" == Darwin ]] || { echo "A macOS runner is required" >&2; exit 1; }
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

name=SwiftGlint
destination="$1"
parent="$(dirname "$destination")"
mkdir -p "$parent"
stage="$(mktemp -d "$parent/.$name.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$bin" "$resources"

swift build --arch arm64 -c release --product "$name"
products="$(swift build --arch arm64 -c release --show-bin-path)"
install -m 755 "$products/$name" "$bin/$name"

install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" == "$name" ]]

iconset="$stage/AppIcon.iconset"
mkdir -p "$iconset"
swift Scripts/render-icon.swift "$iconset"
iconutil -c icns "$iconset" -o "$resources/AppIcon.icns"


# Only use the reviewed public SQLite dictionaries. Include both attribution files
# and manifests, never a user's override directory. A local mirror is optional.
dict="$resources/Dictionaries"
source_url=https://raw.githubusercontent.com/jsogn/Glint/8f5ccb887fc2d4907b66f673192c520315853a99/Resources/Plugins
mkdir -p "$dict/dict-cedict" "$dict/dict-ecdict"
fetch_dictionary_file() {
    local path="$1" digest="$2" file="$dict/$1"
    if [[ -n "${GLINT_DICTIONARY_SOURCE:-}" ]]; then
        install -m 644 "$GLINT_DICTIONARY_SOURCE/$path" "$file"
    else
        curl --fail --silent --show-error --retry 3 --max-time 120 --proto '=https' \
            --output "$file" "$source_url/$path"
    fi
    if [[ "$(shasum -a 256 "$file" | awk '{print $1}')" != "$digest" ]]; then
        echo "Unexpected dictionary checksum for $path" >&2
        exit 1
    fi
}
fetch_dictionary_file dict-cedict/cedict.sqlite3 6ceae80b10e4003913a8435cea33988246a4e94e09260f53af0e1f2e5e46cf3b
fetch_dictionary_file dict-cedict/NOTICE.txt d6c58aecd4950209e9718b50e24bf280b42874d27df70cdbc8b3356d691cfe8b
fetch_dictionary_file dict-cedict/manifest.json 87b5961ea19c96973f5daac65eb1a47017b8a6a38705254b314cfbd8a500fee9
fetch_dictionary_file dict-ecdict/ecdict_rank.sqlite3 54ed081d80fb17c8ceca469acdd3c336284e0e07b8760c850b5cb1e403762d0e
fetch_dictionary_file dict-ecdict/LICENSE.txt f8552dd246f61a4e064569eae6194a01c6b3d63b03bf27c6ca863593c549ed0f
fetch_dictionary_file dict-ecdict/manifest.json 76a045f1b0caf5161748cce31aada0c6cc5d3249c38c64f29719c8725b1bfc20

cat > "$dict/SOURCES.txt" <<EOF
CC-CEDICT by the CC-CEDICT community, published by MDBG, derived from CEDICT.
Copyright (C) 1997, 1998 Paul Andrew Denisowski.
https://cc-cedict.org/ — CC BY-SA 4.0, see dict-cedict/NOTICE.txt.
ECDICT by Linwei, https://github.com/skywind3000/ECDICT — MIT, see dict-ecdict/LICENSE.txt.
SQLite conversions distributed unchanged from Glint at $source_url
SwiftGlint adds an English lookup index derived from ECDICT under the same MIT license.
EOF
(
    cd "$dict/dict-ecdict"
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
    [[ "$(sqlite3 -readonly english_index.sqlite3 'PRAGMA quick_check;')" == ok ]]
)

codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
for binary in "$bin"/*; do
    [[ "$(lipo -archs "$binary")" == arm64 ]] || { echo "Unexpected architecture" >&2; exit 1; }
done
mv "$app" "$destination"
printf 'Built %s\n' "$destination"
