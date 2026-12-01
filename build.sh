#!/bin/zsh
# Builds build/FakeID.app.   ./build.sh [install]
# Signs with "FakeID Signing" if scripts/setup-signing.sh was run, else ad hoc.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(<VERSION)
APP=build/FakeID.app
MODEL=build/AuraFace.mlmodelc
UPDATE_KEY=$(<Resources/update-key.pub)

[[ -d $MODEL ]] || scripts/fetch-model.sh
swift build -c release --product FakeID --arch arm64 --arch x86_64
BIN=$(swift build -c release --product FakeID --arch arm64 --arch x86_64 --show-bin-path)/FakeID

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/FakeID"
cp -R "$MODEL" Resources/*.lproj "$APP/Contents/Resources/"
cp LICENSE THIRD_PARTY.md licenses/AuraFace-LICENSE.md "$APP/Contents/Resources/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.dr-apple.fakeid</string>
  <key>CFBundleName</key><string>FakeID</string>
  <key>CFBundleDisplayName</key><string>FakeID for Mac</string>
  <key>CFBundleExecutable</key><string>FakeID</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCameraUsageDescription</key><string>FakeID compares your face with the enrolled one, on this Mac only.</string>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
  <key>FakeIDUpdateKey</key><string>$UPDATE_KEY</string>
</dict></plist>
EOF

KEYCHAIN=$HOME/Library/Keychains/fakeid-signing.keychain-db
SIGN=(--sign -)
if [[ -f $KEYCHAIN ]]; then
  security find-generic-password -s fakeid-signing-keychain -w | { read -r P; print -r -- "unlock-keychain -p \"$P\" \"$KEYCHAIN\""; } | security -i
  ID=$(security find-certificate -c "FakeID Signing" -Z "$KEYCHAIN" | awk '/SHA-1 hash/{print $NF}')
  SIGN=(--sign "$ID" --keychain "$KEYCHAIN")
else
  echo "note: ad-hoc signature, in-app updates and persistent permissions are unavailable"
fi
codesign --force --options runtime --timestamp=none --entitlements Resources/FakeID.entitlements "${SIGN[@]}" "$APP"
codesign --verify --strict "$APP"
echo "built $APP $VERSION"

if [[ ${1:-} == install ]]; then
  pkill -x FakeID || true
  rm -rf /Applications/FakeID.app
  ditto "$APP" /Applications/FakeID.app
  open /Applications/FakeID.app
fi
