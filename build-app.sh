#!/bin/sh
# Builds MatchCal.app next to this script. Unsigned; for local use.
set -e
cd "$(dirname "$0")"
mkdir -p build
swiftc -O -swift-version 5 -parse-as-library -enable-bare-slash-regex -target arm64-apple-macos14.0 \
  Sources/MatchCal/*.swift -o build/MatchCal
APP=MatchCal.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp build/MatchCal "$APP/Contents/MacOS/MatchCal"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>MatchCal</string>
  <key>CFBundleIdentifier</key><string>local.matchcal</string>
  <key>CFBundleExecutable</key><string>MatchCal</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"
