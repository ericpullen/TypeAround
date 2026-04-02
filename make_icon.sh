#!/bin/bash
set -e

if [ -z "$1" ]; then
    echo "Usage: ./make_icon.sh <input.png>"
    echo "Creates AppIcon.icns from a PNG (should be at least 1024x1024)."
    exit 1
fi

INPUT="$1"

if [ ! -f "$INPUT" ]; then
    echo "Error: File not found: $INPUT"
    exit 1
fi

ICONSET="AppIcon.iconset"
OUTPUT="AppIcon.icns"

rm -rf "$ICONSET"
mkdir "$ICONSET"

sizes=(16 32 64 128 256 512 1024)
for size in "${sizes[@]}"; do
    sips -z "$size" "$size" "$INPUT" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
done

# macOS expects @2x variants named after the base size.
cp "$ICONSET/icon_32x32.png"    "$ICONSET/icon_16x16@2x.png"
cp "$ICONSET/icon_64x64.png"    "$ICONSET/icon_32x32@2x.png"
cp "$ICONSET/icon_256x256.png"  "$ICONSET/icon_128x128@2x.png"
cp "$ICONSET/icon_512x512.png"  "$ICONSET/icon_256x256@2x.png"
cp "$ICONSET/icon_1024x1024.png" "$ICONSET/icon_512x512@2x.png"

# Remove sizes that aren't standard base sizes.
rm "$ICONSET/icon_64x64.png"
rm "$ICONSET/icon_1024x1024.png"

iconutil -c icns "$ICONSET" -o "$OUTPUT"
rm -rf "$ICONSET"

echo "Created $OUTPUT"
