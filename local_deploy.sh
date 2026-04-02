#!/bin/bash
set -e

./build.sh "$@"

echo "==> Installing to /Applications..."
rm -rf /Applications/TypeAround.app
mv TypeAround.app /Applications/

echo "Done! TypeAround.app installed to /Applications"
