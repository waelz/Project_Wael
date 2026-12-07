#!/usr/bin/env bash
# Builds "Mouse Jiggler.app" into ./build. Usage: ./build.sh [--install]
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Mouse Jiggler.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos13.0" \
  -framework AppKit -framework IOKit -framework ApplicationServices \
  Sources/main.swift -o "$APP/Contents/MacOS/MouseJiggler"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Mouse Jiggler</string>
  <key>CFBundleDisplayName</key><string>Mouse Jiggler</string>
  <key>CFBundleIdentifier</key><string>com.waelzouaoui.mousejiggler</string>
  <key>CFBundleExecutable</key><string>MouseJiggler</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc sign so macOS keeps the Accessibility permission between launches.
codesign --force --deep --sign - "$APP"
echo "Built: $PWD/$APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/Mouse Jiggler.app"
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/Mouse Jiggler.app"
fi
