#!/bin/sh
# Builds "Paperloft.app" and a DMG into dist/. Needs Xcode's Swift toolchain; the icon step (first
# run only, then cached in AppIcon.icns; delete it after changing brand/make-brand.py) needs Pillow: pip3 install pillow
set -e
cd "$(dirname "$0")"
VERSION=0.9.0
BUILD=15
APP="dist/app.noindex/Paperloft.app"   # Spotlight skips *.noindex, so only the installed app shows up
DMG="dist/Paperloft-$VERSION.dmg"

swift build -c release

if [ ! -f AppIcon.icns ]; then
  python3 ../../brand/make-brand.py
  iconutil -c icns AppIcon.iconset -o AppIcon.icns
  rm -rf AppIcon.iconset
fi

rm -rf "$APP" "$DMG"   # older builds in dist/ stay
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/NotesSync "$APP/Contents/MacOS/Paperloft"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R ../../brand/covers "$APP/Contents/Resources/Covers"   # drawn by brand/make-covers.py
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Paperloft</string>
  <key>CFBundleDisplayName</key><string>Paperloft</string>
  <key>CFBundleIdentifier</key><string>com.openvibes.paperloft</string>
  <key>CFBundleExecutable</key><string>Paperloft</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright 2026 OpenVibes</string>
  <!-- The sync server is plain HTTP on a private (Tailscale) network. -->
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key><true/>
  </dict>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --sign - "$APP"
codesign --verify --verbose=1 "$APP"

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Paperloft" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
ls -lh dist
