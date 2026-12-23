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
        echo "Уже существует $dest/$name. Выбери другую папку." >&2
        exit 1
    fi
done
work=$(mktemp -d)
work=$(cd "$work" && pwd)
trap 'rm -rf "$work"' EXIT
git archive --format=tar --output="$work/code.tar" HEAD -- go7 mac skill desktop koreader LICENSE README.md MAC.md tests/sample.py
cd "$work"
tar -xf code.tar
./desktop/build.sh "$work"
app="Story Guide.app"
cmp desktop/art/StoryGuide.icns "$app/Contents/Resources/StoryGuide.icns"
test "$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")" = StoryGuide.icns
gen=skill/go7-story-guide/generator
mkdir -p "$gen"
cp -R go7 mac LICENSE MAC.md "$gen/"
cp LICENSE koreader/plugins/go7story.koplugin/
cp README.md koreader/plugins/go7story.koplugin/
python3 -B tests/sample.py "$work/test.epub"
for cli in "$app/Contents/Resources/go7" skill/go7-story-guide/scripts/go7; do
    GO7_HOME="" "./$cli" plan "$work/test.epub" --json >/dev/null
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
