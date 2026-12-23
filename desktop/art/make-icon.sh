#!/bin/sh
# Regenerate the checked-in macOS icon from its vector source (brew install librsvg).
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
setdir="$work/StoryGuide.iconset"
mkdir "$setdir"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        px=$((size * scale))
        tag=
        if [ "$scale" = 2 ]; then tag=@2x; fi
        rsvg-convert -w "$px" -h "$px" StoryGuide.svg -o "$setdir/icon_${size}x${size}${tag}.png"
    done
done
iconutil -c icns "$setdir" -o "$work/StoryGuide.icns"
mv "$work/StoryGuide.icns" StoryGuide.icns
