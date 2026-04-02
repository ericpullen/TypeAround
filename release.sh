#!/bin/bash
set -e

if [ -z "$1" ]; then
    echo "Usage: ./release.sh <version>"
    echo "Example: ./release.sh 1.0.0"
    exit 1
fi

VERSION="$1"
TAG="v${VERSION}"
ZIP_NAME="TypeAround-${VERSION}.zip"

# Check for uncommitted changes.
if ! git diff-index --quiet HEAD --; then
    echo "Error: You have uncommitted changes. Commit or stash them first."
    exit 1
fi

# Check that the tag doesn't already exist.
if git rev-parse "$TAG" >/dev/null 2>&1; then
    echo "Error: Tag $TAG already exists."
    exit 1
fi

# Check that gh CLI is available.
if ! command -v gh >/dev/null 2>&1; then
    echo "Error: GitHub CLI (gh) is not installed."
    exit 1
fi

echo "==> Building TypeAround v${VERSION}..."
./build.sh "$VERSION"

echo "==> Creating zip..."
zip -r "$ZIP_NAME" TypeAround.app

echo "==> Tagging $TAG..."
git tag "$TAG"
git push origin "$TAG"

echo "==> Creating GitHub release..."
gh release create "$TAG" "$ZIP_NAME" \
    --title "$TAG" \
    --generate-notes

echo "==> Cleaning up..."
rm "$ZIP_NAME"
rm -rf TypeAround.app

echo "Done! Released $TAG"
echo "https://github.com/$(gh repo view --json nameWithOwner -q .nameWithOwner)/releases/tag/$TAG"
