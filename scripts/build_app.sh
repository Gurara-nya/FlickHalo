#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${1:-release}"
cd "$ROOT_DIR"

swift build -c "$CONFIGURATION" --product FlickHalo
BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
OUT_DIR="$ROOT_DIR/dist"
mkdir -p "$OUT_DIR"
STAGING="$(mktemp -d "$ROOT_DIR/.build/FlickHalo-package.XXXXXXXX")"
trap 'rm -r -- "$STAGING"' EXIT
APP="$STAGING/FlickHalo.app"
ICONSET="$STAGING/FlickHalo.iconset"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ICONSET"

install -m 755 "$BIN_DIR/FlickHalo" "$APP/Contents/MacOS/FlickHalo"
if [ "$CONFIGURATION" = "release" ]; then
    # SwiftPM includes a debug map with absolute build paths. Remove it before signing.
    xcrun strip -S "$APP/Contents/MacOS/FlickHalo"
fi
mkdir -p "$APP/Contents/Frameworks" "$APP/Contents/Resources/Rime"
install -m 755 Vendor/librime.1.dylib "$APP/Contents/Frameworks/librime.1.dylib"
cp -R Vendor/Rime/build "$APP/Contents/Resources/Rime/"
cp -R Vendor/Licenses "$APP/Contents/Resources/"
lipo -verify_arch arm64 "$APP/Contents/Frameworks/librime.1.dylib"
codesign --force --sign - "$APP/Contents/Frameworks/librime.1.dylib"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/LICENSE"
printf 'APPL????' > "$APP/Contents/PkgInfo"
for size in 16 32 128 256 512; do
    sips -s format png -Z "$size" Resources/FlickHalo.svg --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -s format png -Z "$((size * 2))" Resources/FlickHalo.svg --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/FlickHalo.icns"

codesign --force --sign - "$APP"
codesign --verify --strict --deep "$APP"
if [ -e "$OUT_DIR/FlickHalo.app" ]; then
    mv "$OUT_DIR/FlickHalo.app" "$STAGING/prior.app"
fi
mv "$APP" "$OUT_DIR/FlickHalo.app"
echo "Built $OUT_DIR/FlickHalo.app"
