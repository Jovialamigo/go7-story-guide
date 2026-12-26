#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
dest="${1:-dist}"
mkdir -p "$dest"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/Story Guide.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>StoryGuide</string>
<key>CFBundleIdentifier</key><string>local.go7.storyguide</string>
<key>CFBundleDisplayName</key><string>Story Guide</string>
<key>CFBundleIconFile</key><string>StoryGuide.icns</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
<key>CFBundleName</key><string>Story Guide</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>14</string>
<key>CFBundleShortVersionString</key><string>1.7.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
python3 -B - "$contents/Resources" <<'PY'
import sys,shutil
from pathlib import Path
out=Path(sys.argv[1])
for path in [Path('go7'),Path('MAC.md'),Path('MAC.en.md'),Path('LICENSE'),*Path('mac').rglob('*')]:
    if not path.is_file() or (path.parts[0]=='mac' and path.suffix not in {'.py','.lua'}):continue
    dest=out/path
    dest.parent.mkdir(parents=True,exist_ok=True)
    shutil.copy2(path,dest)
PY
cp desktop/art/StoryGuide.icns "$contents/Resources/"
plutil -lint "$contents/Info.plist"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx14.0" desktop/StoryGuide.swift -o "$contents/MacOS/StoryGuide"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [ -e "$dest/Story Guide.app" ]; then
    echo "Story Guide.app already exists in $dest. Choose a new directory." >&2
    exit 1
fi
ditto "$app" "$dest/Story Guide.app"
codesign --verify --strict "$dest/Story Guide.app"
