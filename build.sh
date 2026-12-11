#!/bin/bash
# Builds MacFan.app next to this script. No Xcode project needed.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/MacFan.app
rm -rf build && mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

[ -f Resources/AppIcon.icns ] || swift Tools/make-icon.swift Resources/AppIcon.icns
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

clang -O2 -Wall -c Shared/smc.c -o build/smc.o
clang -O2 -Wall Shared/smcfan.c build/smc.o -framework IOKit -o "$APP/Contents/Resources/smcfan"
swiftc -O -swift-version 5 -parse-as-library -import-objc-header Shared/smc.h \
  Sources/*.swift build/smc.o -framework IOKit -o "$APP/Contents/MacOS/MacFan"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>MacFan</string>
  <key>CFBundleIdentifier</key><string>local.macfan</string>
  <key>CFBundleExecutable</key><string>MacFan</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

codesign --force --sign - "$APP/Contents/Resources/smcfan"
codesign --force --sign - "$APP"
echo "Built $PWD/$APP"
