#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

# Local sandbox build. Store archives use the team's signing settings in Xcode.
xcodebuild -quiet -project Roundly.xcodeproj -scheme Roundly -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$PWD/.build/Xcode" \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build

app="$PWD/build/Roundly.app"
mkdir -p build
ditto .build/Xcode/Build/Products/Release/Roundly.app "$app"
codesign --verify --deep --strict "$app"
printf 'Built %s\n' "$app"
