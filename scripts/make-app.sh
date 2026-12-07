#!/bin/bash
# Builds NewtonBridge.app (Apple Silicon) from the Swift package and bundles libusb.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product NewtonBridgeApp
APP=dist/NewtonBridge.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
cp .build/release/NewtonBridgeApp "$APP/Contents/MacOS/NewtonBridge"
LIBUSB=$(readlink -f "$(brew --prefix libusb)/lib/libusb-1.0.0.dylib")
cp "$LIBUSB" "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
chmod u+w "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
install_name_tool -id @rpath/libusb-1.0.0.dylib "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
OLD=$(otool -L "$APP/Contents/MacOS/NewtonBridge" | awk '/libusb/ {print $1}')
[ -n "$OLD" ] && install_name_tool -change "$OLD" @rpath/libusb-1.0.0.dylib "$APP/Contents/MacOS/NewtonBridge"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/NewtonBridge" 2>/dev/null || true
mkdir -p "$APP/Contents/Resources"; cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>NewtonBridge</string>
<key>CFBundleIdentifier</key><string>org.newtonbridge.app</string>
<key>CFBundleExecutable</key><string>NewtonBridge</string>
<key>CFBundleVersion</key><string>0.1.0</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP"   # ad-hoc; use a Developer ID for distribution/notarization
echo "Built $APP"
