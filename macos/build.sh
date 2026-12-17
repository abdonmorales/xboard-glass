#!/bin/sh
# Builds "XBoard Glass.app" into macos/build.
set -e
cd "$(dirname "$0")"
swift build -c release
app="build/XBoard Glass.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/pieces"
cp "$(swift build -c release --show-bin-path)/XBoardGlass" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
for c in White Black; do
  for p in King Queen Rook Bishop Knight Pawn; do
    cp "../svg/$c$p.svg" "$app/Contents/Resources/pieces/"
  done
done
codesign --force --sign - "$app"
echo "Built $PWD/$app"
