#!/bin/sh
# Offline checks only. The optional KOReader integration uses a synthetic EPUB.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 -B tests/check_mac.py
python3 -B tests/check_language.py
luajit tests/language.lua ${KOREADER_SRC:+"$KOREADER_SRC"}
python3 -B tests/check_11.py
python3 -B tests/check_15.py
python3 -B tests/check_encounters.py
python3 -B tests/check_features.py
luajit tests/reading.lua
luajit tests/strict.lua
luajit tests/review.lua
luajit tests/position.lua
python3 -B tests/check_world.py
python3 -B tests/check_mentions.py
luajit tests/mentions.lua
luajit tests/results.lua
luajit tests/passages.lua
luajit tests/world.lua "$work"
luajit tests/boundaries.lua "$work"
for file in koreader/plugins/go7story.koplugin/*.lua; do
    GO7_LUA="$file" luajit -e 'assert(loadfile(os.getenv("GO7_LUA")))'
done
luajit tests/names.lua "$work"
luajit tests/wifi.lua
luajit tests/settings.lua "$work"
export LUA_PATH="./mac/lua/?.lua;;"
luajit tests/providers.lua
luajit tests/ai.lua "${KOREADER_SRC:-$work}"
python3 -B tests/sample.py "$work/sample.epub"
./skill/go7-story-guide/scripts/go7 plan "$work/sample.epub" --json
if [ -z "${KOREADER_SRC:-}" ]; then
    echo "Set KOREADER_SRC for the extra SHA-256, cache and reader UI tests."
    exit 0
fi
luajit tests/resume.lua "$KOREADER_SRC" "$work"
luajit tests/question_cache.lua "$KOREADER_SRC" "$work"
PYTHONPATH=tests python3 -B - "$work" <<'PY'
from check_mac import MacTests, export
from pathlib import Path
import shutil, sys
work = Path(sys.argv[1])
case = MacTests()
case.setUp()
try:
    shutil.copyfile(case.epub, work / "sample.epub")
    export(case.book, case.compile(), work)
finally:
    case.doCleanups()
PY
python3 -B tests/check_edition.py "$work/koreader/storyguides/Две станции.go7.json" "$work/sample.epub"
luajit tests/reader.lua "$KOREADER_SRC" "$work/sample.epub" "$work/koreader" demo "Две станции.go7.json"
