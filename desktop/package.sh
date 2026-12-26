#!/bin/sh
# Build the app, skill and plugin from the same commit, never from a book workspace.
set -eu
cd "$(dirname "$0")/.."
dest=${1:-dist}
mkdir -p "$dest"
dest=$(cd "$dest" && pwd)
mac="Story-Guide-Mac-$(uname -m).zip"
skill=Story-Guide-Skill.zip
plugin=Story-Guide-KOReader.zip
for name in "$mac" "$skill" "$plugin" SHA256SUMS; do
    if [ -e "$dest/$name" ]; then
        echo "File already exists at $dest/$name. Choose a new directory." >&2
        exit 1
    fi
done
work=$(mktemp -d)
work=$(cd "$work" && pwd)
trap 'rm -rf "$work"' EXIT
commit=$(git rev-parse HEAD)
git archive --format=tar --output="$work/code.tar" "$commit" -- go7 mac skill desktop koreader LICENSE README.md README.ru.md MAC.md MAC.en.md tests/sample.py
cd "$work"
tar -xf code.tar
./desktop/build.sh "$work"
app="Story Guide.app"
cmp desktop/art/StoryGuide.icns "$app/Contents/Resources/StoryGuide.icns"
test "$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")" = StoryGuide.icns
app_version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
plugin_version=$(luajit -e 'print(dofile("koreader/plugins/go7story.koplugin/_meta.lua").version)')
python3 -B - "$app_version" "$plugin_version" <<'PY'
import re, sys
from mac.guide_features import VERSION

# The KOReader catalog requires all three components, even for a minor release.
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", VERSION) or sys.argv[1:] != [VERSION, VERSION]:
    raise SystemExit(f"Version mismatch or invalid format: generator {VERSION}, app {sys.argv[1]}, plugin {sys.argv[2]}")
PY
gen=skill/go7-story-guide/generator
mkdir -p "$gen"
cp -R go7 mac LICENSE MAC.md MAC.en.md "$gen/"
reader=koreader/plugins/go7story.koplugin
cp LICENSE MAC.md MAC.en.md "$reader/"
# Keep setup instructions offline. Link the galleries and developer docs to this build.
python3 -B - "$reader" "$commit" <<'PY'
from pathlib import Path
import sys

web = "https://github.com/Jovialamigo/go7-story-guide/blob/" + sys.argv[2]
for name, heading, anchor in [
    ("README.md", "A look inside", "a-look-inside"),
    ("README.ru.md", "Как выглядит справочник", "как-выглядит-справочник"),
]:
    text = Path(name).read_text(encoding="utf-8")
    start = text.index("## " + heading)
    end = text.index("\n## ", start)
    text = text[:start] + f"[{heading}]({web}/{name}#{anchor})\n" + text[end:]
    text = text.replace("](docs/TECHNICAL.md)", f"]({web}/docs/TECHNICAL.md)")
    (Path(sys.argv[1]) / name).write_text(text, encoding="utf-8")
PY
python3 -B tests/sample.py "$work/test.epub"
for cli in "$app/Contents/Resources/go7" skill/go7-story-guide/scripts/go7; do
    for lang in ru en; do
        GO7_HOME="" "./$cli" plan "$work/test.epub" --language "$lang" --json >/dev/null
    done
done
export COPYFILE_DISABLE=1
/usr/bin/zip -qrX "$mac" "$app"
(cd skill && /usr/bin/zip -qrX "../$skill" go7-story-guide)
(cd koreader/plugins && /usr/bin/zip -qrX "../../$plugin" go7story.koplugin)
for name in "$mac" "$skill" "$plugin"; do
    /usr/bin/unzip -tq "$name"
done
shasum -a 256 "$mac" "$skill" "$plugin" > SHA256SUMS
cp "$mac" "$skill" "$plugin" SHA256SUMS "$dest/"
