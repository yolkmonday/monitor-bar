#!/usr/bin/env bash
# Build MonitorBar.app and install it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/MonitorBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -parse-as-library Sources/main.swift -o "$APP/Contents/MacOS/MonitorBar"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>MonitorBar</string>
  <key>CFBundleIdentifier</key><string>com.yolk.monitorbar</string>
  <key>CFBundleExecutable</key><string>MonitorBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"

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
