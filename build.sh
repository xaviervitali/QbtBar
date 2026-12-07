#!/bin/zsh
# Compile QbtBar et crée QbtBar.app à côté de ce script.
set -e
cd "$(dirname "$0")"
APP=QbtBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Binaire universel : Mac Apple Silicon et Intel.
TMP=$(mktemp -d)
for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -target $arch-apple-macos13.0 -o "$TMP/QbtBar-$arch" main.swift
done
lipo -create "$TMP/QbtBar-arm64" "$TMP/QbtBar-x86_64" -output "$APP/Contents/MacOS/QbtBar"
rm -rf "$TMP"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.qbtbar</string>
  <key>CFBundleName</key><string>QbtBar</string>
  <key>CFBundleExecutable</key><string>QbtBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict>
</plist>
PLIST
codesign --force -s - "$APP"
echo "OK : $(pwd)/$APP"
