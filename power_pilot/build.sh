#!/usr/bin/env bash
# Builds "PowerPilot.app" into ./build. Usage: ./build.sh [--install]
set -euo pipefail
cd "$(dirname "$0")"

APP="build/PowerPilot.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos13.0" \
  -framework AppKit -framework SwiftUI -framework Charts -framework IOKit \
  -framework ServiceManagement -framework UserNotifications \
  Sources/*.swift -o "$APP/Contents/MacOS/PowerPilot"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PowerPilot</string>
  <key>CFBundleDisplayName</key><string>PowerPilot</string>
  <key>CFBundleIdentifier</key><string>com.waelzouaoui.powerpilot</string>
  <key>CFBundleExecutable</key><string>PowerPilot</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>fr</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>PowerPilot demande le mot de passe administrateur pour activer le mode économie d'énergie.</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "Built: $PWD/$APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x PowerPilot || true
  rm -rf "/Applications/PowerPilot.app"
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/PowerPilot.app"
fi
