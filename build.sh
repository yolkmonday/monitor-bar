#!/usr/bin/env bash
# Build MonitorBar.app (arm64).
#   ./build.sh                      ad-hoc sign, install to ~/Applications, launch at login
#   SIGN_IDENTITY="Developer ID Application: ..." INSTALL=0 ./build.sh   (used by release.sh)
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${VERSION:-$(cat VERSION)}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
INSTALL="${INSTALL:-1}"

APP="build/MonitorBar.app"
rm -rf "$APP" build/AppIcon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset

swiftc -O -parse-as-library -target arm64-apple-macos14.0 Sources/main.swift -o "$APP/Contents/MacOS/MonitorBar"

# App icon: icon/AppIcon.png (1024, already masked) -> AppIcon.icns
for s in 16 32 128 256 512; do
  sips -z $s $s icon/AppIcon.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) icon/AppIcon.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>MonitorBar</string>
  <key>CFBundleIdentifier</key><string>com.yolk.monitorbar</string>
  <key>CFBundleExecutable</key><string>MonitorBar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
echo "built: $APP ($VERSION)"

[ "$INSTALL" = "1" ] || exit 0

pkill -x MonitorBar || true
rm -rf "$HOME/Applications/MonitorBar.app"
cp -R "$APP" "$HOME/Applications/"

# Launch at login via LaunchAgent (idempotent).
LABEL="com.yolk.monitorbar"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/usr/bin/open</string><string>-a</string><string>$HOME/Applications/MonitorBar.app</string></array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$AGENT"

echo "installed: $HOME/Applications/MonitorBar.app (+ launch at login)"
