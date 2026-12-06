#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP=build/MousePlusPermissionProbe.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"
xcrun swiftc -O -o "$APP/Contents/MacOS/MousePlusPermissionProbe" main.swift
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.xpycode.MousePlusPermissionProbe</string>
<key>CFBundleName</key><string>MousePlusPermissionProbe</string>
<key>CFBundleExecutable</key><string>MousePlusPermissionProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
ID=$(security find-identity -v -p codesigning | grep "Apple Development" | head -1 | awk '{print $2}' || true)
if [ -n "$ID" ]; then
  echo "Signing with Apple Development identity $ID"
  codesign --force --sign "$ID" "$APP"
else
  echo "WARNING: no Apple Development identity found; signing ad-hoc. Permission may not survive rebuilds." >&2
  codesign --force --sign - "$APP"
fi
echo "Built: $(pwd)/$APP"
