#!/bin/bash
set -e

APP_NAME="TypeAround.app"
BINARY_NAME="TypeAround"
CONTENTS="$APP_NAME/Contents"
SWIFT_SOURCE="TypeAround.swift"
PLIST_SOURCE="Info.plist"

# Use version from argument, or read the default from the Swift source.
if [ -n "$1" ]; then
    VERSION="$1"
else
    VERSION=$(grep -o 'let appVersion = "[^"]*"' "$SWIFT_SOURCE" | head -1 | sed 's/.*"\(.*\)"/\1/')
    echo "No version specified — using $VERSION from $SWIFT_SOURCE"
fi

echo "Building TypeAround v${VERSION}..."

echo "Cleaning..."
rm -rf "$APP_NAME"

# Stamp the version into a working copy of the Swift source.
SWIFT_STAMPED=$(mktemp).swift
sed "s/let appVersion = \"[^\"]*\"/let appVersion = \"$VERSION\"/" "$SWIFT_SOURCE" > "$SWIFT_STAMPED"

echo "Compiling..."
swiftc "$SWIFT_STAMPED" -o "$BINARY_NAME" -framework AppKit -framework Security
rm "$SWIFT_STAMPED"

echo "Building app bundle..."
mkdir -p "$CONTENTS/MacOS"
mkdir -p "$CONTENTS/Resources"
mv "$BINARY_NAME" "$CONTENTS/MacOS/"

# Include app icon if present.
ICON_SOURCE="AppIcon.icns"
if [ -f "$ICON_SOURCE" ]; then
    cp "$ICON_SOURCE" "$CONTENTS/Resources/"
    echo "Included app icon."
else
    echo "Note: No $ICON_SOURCE found — app will use a default icon."
fi

# Stamp the version into Info.plist inside the bundle.
PLIST_DEST="$CONTENTS/Info.plist"
cp "$PLIST_SOURCE" "$PLIST_DEST"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST_DEST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$PLIST_DEST"

echo "Code signing..."
codesign --force --options runtime --entitlements TypeAround.entitlements --sign "Developer ID Application: Eric Pullen (WWX7ZCUUTH)" "$APP_NAME"

echo "Done! Built \"$APP_NAME\" (v${VERSION})"
echo "Move to /Applications, then grant Accessibility access in:"
echo "  System Settings → Privacy & Security → Accessibility"
