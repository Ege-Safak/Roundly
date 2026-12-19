#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
bin="$(swift build -c release --show-bin-path)"
app="$PWD/build/Roundly.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
plutil -lint Resources/Info.plist
install -m 644 Resources/Info.plist "$contents/Info.plist"
install -m 644 LICENSE "$contents/Resources/Roundly-LICENSE.txt"
install -m 755 "$bin/Roundly" "$contents/MacOS/Roundly"
install -m 755 "$bin/roundly-tool" "$contents/Resources/roundly-tool"

iconset="$PWD/.build/Roundly.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    base="$iconset/icon_${size}x${size}"
    sips -Z "$size" Resources/Roundly.png --out "$base.png" >/dev/null
    sips -Z "$((size * 2))" Resources/Roundly.png --out "$base@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$contents/Resources/Roundly.icns"

codesign --force --sign - "$contents/Resources/roundly-tool"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
printf 'Built %s\n' "$app"
