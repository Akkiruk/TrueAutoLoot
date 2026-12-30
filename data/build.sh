#!/bin/sh
# Refreshes the quest item list, turns the loca xml into game format inside src, then packs it.
# Run from Git Bash: sh build.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../src"
divine="${DIVINE:-/c/Users/rboon/Tools/Divine/Divine.exe}"
w() { cygpath -w "$1"; }

# a global nothing sets is nil in game and fails quietly, catch it here
python -I "$here/../../tools/lua-globals.py" "$src"/Mods/*/ScriptExtender/Lua

# what the quest scripts of the game and installed mods look at: never picked up, glows instead
goals="$(sh "$here/../../tools/pull_goals.sh")" &&
    python -I "$here/quest_notes.py" "$(w "$goals")" "$(w "$src")" ||
    echo "quest item list refresh failed, using the old one"

mkdir -p "$src/Localization/English" "$here/../ready"
"$divine" -g bg3 -a convert-loca -s "$(w "$here/TrueAutoLoot.xml")" -d "$(w "$src/Localization/English/TrueAutoLoot.loca")"
# other languages, same handles: loca/<Language>.xml
for f in "$here"/loca/*.xml; do
    [ -f "$f" ] || continue
    lang="$(basename "$f" .xml)"
    mkdir -p "$src/Localization/$lang"
    "$divine" -g bg3 -a convert-loca -s "$(w "$f")" -d "$(w "$src/Localization/$lang/TrueAutoLoot.loca")"
done
# Latin American Spanish is a language of its own in the game
mkdir -p "$src/Localization/LatinSpanish"
cp "$src/Localization/Spanish/TrueAutoLoot.loca" "$src/Localization/LatinSpanish/"
"$divine" -g bg3 -a create-package -c lz4 -s "$(w "$src")" -d "$(w "$here/../ready/TrueAutoLoot.pak")"
