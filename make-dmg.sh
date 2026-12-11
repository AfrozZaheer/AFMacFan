#!/bin/bash
# Builds AFMacFan and packages it as dist/AFMacFan-<version>.dmg for sharing.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
APP=build/AFMacFan.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
STAGE=build/dmg
DMG=dist/AFMacFan-$VERSION.dmg

rm -rf "$STAGE" && mkdir -p "$STAGE" dist
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/How to Open.txt" <<TXT
AFMacFan $VERSION: how to install
====================================

Needs a Mac with Apple Silicon (M1 or newer) and macOS 15 or later.

1. Drag AFMacFan onto the Applications folder.

2. Open AFMacFan from Applications.
   macOS will say it can't verify the developer, because this free build
   isn't notarized by Apple. Click "Done" (not "Move to Trash").

3. Open System Settings > Privacy & Security, scroll down, and click
   "Open Anyway" next to AFMacFan. Enter your password.
   You only need to do this the first time.

   (Or, in Terminal:  xattr -dr com.apple.quarantine /Applications/AFMacFan.app)

4. To control the fans, click "Install Helper" on the Home tab and enter
   your password once. Temperatures and Hot Apps work without it.

To uninstall: quit AFMacFan, delete it from Applications, then in Terminal run
   sudo rm /usr/local/libexec/afmacfan-smcfan

Source code: https://github.com/AfrozZaheer/AFMacFan
TXT

rm -f "$DMG"
hdiutil create -volname "AFMacFan $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
echo "Created $PWD/$DMG"
