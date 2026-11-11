#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
SDK_FLAGS=(-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK_PATH")
swift build -c release "$@" "${SDK_FLAGS[@]}"
BIN_PATH="$(swift build -c release "$@" "${SDK_FLAGS[@]}" --show-bin-path)"
APP="build/Vertigo.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH/Vertigo" "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"

# Build the macOS icon from the 1024px master.
ICON_TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$ICON_TMP_DIR"' EXIT
ICONSET="$ICON_TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
# Let Finder and Launch Services detect changes inside an existing app bundle.
touch "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
