#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SDK="$(xcrun --show-sdk-path)"
# Builds for the Mac it runs on: arm64 (Apple Silicon) or x86_64 (Intel).
TARGET="$(uname -m)-apple-macos14.2"
BUILD="$ROOT/build"
APP="$BUILD/MiniEQ.app"

echo "==> Cleaning"
rm -rf "$BUILD"
mkdir -p "$BUILD" "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Building app"
swiftc -O -parse-as-library -swift-version 5 -target "$TARGET" -sdk "$SDK" \
  -module-name MiniEQ \
  "$ROOT"/Sources/App/*.swift "$ROOT"/Sources/Shared/*.swift \
  -o "$APP/Contents/MacOS/MiniEQ"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AutoEQCatalog.json" "$APP/Contents/Resources/AutoEQCatalog.json"

echo "==> App icon"
# Resources/AppIcon.png is the 1024 px master, already on the macOS icon grid
# (824 px body, 100 px margin); sips and iconutil ship with macOS.
ICONSET="$BUILD/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size "$ROOT/Resources/AppIcon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$ROOT/Resources/AppIcon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

echo "==> Signing (ad-hoc)"
# An ad-hoc signature's default requirement is its cdhash, which changes on
# every build, so macOS would forget the System Audio Recording permission each
# time. Pinning the requirement to the bundle ID keeps the grant across builds.
codesign --force --sign - \
  --requirements '=designated => identifier "io.github.matteopetrani.minieq"' \
  "$APP"

echo "==> Done: $APP"
