#!/usr/bin/env bash
# Build, Developer ID sign, notarize and package MonitorBar as a DMG.
# Output: dist/MonitorBar-<version>.dmg
# Needs: Developer ID cert in keychain + `notarytool` keychain profile "notary".
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(cat VERSION)"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Ari Padrian (K4TMF53N3L)}"
PROFILE="${NOTARY_PROFILE:-notary}"
APP="build/MonitorBar.app"
DMG="dist/MonitorBar-$VERSION.dmg"

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait | tee build/notary.log
  grep -q "status: Accepted" build/notary.log || { echo "notarization failed for $1" >&2; exit 1; }
}

VERSION="$VERSION" SIGN_IDENTITY="$IDENTITY" INSTALL=0 ./build.sh

# 1. Notarize + staple the app itself (works offline after copying out of the DMG).
rm -f build/MonitorBar.zip
ditto -c -k --keepParent "$APP" build/MonitorBar.zip
notarize build/MonitorBar.zip
xcrun stapler staple "$APP"

# 2. DMG with drag-to-Applications layout.
rm -rf build/dmg && mkdir -p build/dmg dist
cp -R "$APP" build/dmg/
ln -s /Applications build/dmg/Applications
rm -f "$DMG"
hdiutil create -volname "MonitorBar $VERSION" -srcfolder build/dmg -ov -format UDZO "$DMG" >/dev/null
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

# 3. Gatekeeper checks.
spctl --assess --type execute -vv "$APP"
spctl --assess --type open --context context:primary-signature -vv "$DMG"
shasum -a 256 "$DMG"
echo "release ready: $DMG"
