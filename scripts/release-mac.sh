#!/usr/bin/env bash
# Build, sign, notarize and package the Mac app as a DMG.
#
#   scripts/release-mac.sh            # full release: archive → notarize app → DMG → notarize DMG
#   SKIP_NOTARIZE=1 scripts/release-mac.sh   # local preview of the DMG, no notarization
#
# Notarization uses a notarytool keychain profile (default name: thoughts-notary). Create it once with
#   xcrun notarytool store-credentials thoughts-notary --key <AuthKey.p8> --key-id <KEY_ID> --issuer <ISSUER_ID>
# Requires: Xcode, create-dmg (brew install create-dmg), Python 3 with Pillow.
set -euo pipefail

cd "$(dirname "$0")/.."

PROFILE="${NOTARY_PROFILE:-thoughts-notary}"
TEAM_ID="Q672YJ8657"
SIGN_ID="Developer ID Application"
OUT="build/release"
ARCHIVE="$OUT/Thoughts.xcarchive"
APP="$OUT/export/Thoughts.app"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --timeout 30m
}

if [[ "${1:-}" == --publish ]]; then
  [[ -z "${SKIP_NOTARIZE:-}" && -f "${2:-}" && "$2" == /* && -z "$(git status --porcelain)" ]] || {
    echo "Publishing requires a clean checkout, notarization and an absolute release notes path."
    exit 1
  }
fi
revision=$(git rev-parse HEAD)
rm -rf "$OUT"
mkdir -p "$OUT"

step "Archiving"
xcodebuild archive \
  -project Thoughts.xcodeproj -scheme ThoughtsMac -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates -quiet

step "Exporting with Developer ID"
cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/export" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates -quiet

codesign --verify --deep --strict "$APP"
test -d "$APP/Contents/Frameworks/Sparkle.framework" || { echo "Missing Sparkle framework"; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="$OUT/Thoughts.dmg"  # fixed name so releases/latest/download/Thoughts.dmg always works

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Notarizing the app"
  ditto -c -k --keepParent "$APP" "$OUT/Thoughts.zip"
  notarize "$OUT/Thoughts.zip"
  xcrun stapler staple "$APP"
fi

step "Rendering the DMG background"
python3 DesignSources/dmg_background.py "$OUT/dmg"
tiffutil -cathidpicheck "$OUT/dmg/background.png" "$OUT/dmg/background@2x.png" -out "$OUT/dmg/background.tiff"

step "Building $DMG"
mkdir -p "$OUT/dmg/src"
ditto "$APP" "$OUT/dmg/src/Thoughts.app"
# Layout must match DesignSources/dmg_background.py. The window is 452pt tall: 420pt of content + the title bar.
create-dmg \
  --volname "Thoughts" \
  --volicon "$APP/Contents/Resources/AppIcon.icns" \
  --background "$OUT/dmg/background.tiff" \
  --window-pos 200 140 \
  --window-size 660 452 \
  --text-size 13 \
  --icon-size 104 \
  --icon "Thoughts.app" 180 222 \
  --app-drop-link 480 222 \
  --hide-extension "Thoughts.app" \
  --no-internet-enable \
  --filesystem APFS \
  --codesign "$SIGN_ID: Neel Sharma ($TEAM_ID)" \
  "$DMG" "$OUT/dmg/src"

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Notarizing the DMG"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  step "Verifying"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature -vv "$DMG"
fi

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Signing the update and feed"
  scripts/sign-appcast.sh
  echo "$revision" > "$OUT/revision"
  if [[ "${1:-}" == --publish ]]; then
    scripts/publish-mac.sh "$2"
  fi
fi
step "Done: $DMG"
