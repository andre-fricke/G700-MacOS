#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
app="$PWD/G700 Mac.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>G700Mac</string>
<key>CFBundleIdentifier</key><string>local.g700mac.editor</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleName</key><string>G700 Mac</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSInputMonitoringUsageDescription</key><string>Reads HID responses from the G700 receiver to edit button assignments and DPI in the stored mouse profile.</string>
</dict></plist>
PLIST
xcrun swiftc -swift-version 5 -module-cache-path /private/tmp/g700-receiver-build-cache -framework Cocoa -framework IOKit -framework UniformTypeIdentifiers Sources/Profile.swift Sources/HID.swift Sources/Actions.swift Sources/Editor.swift -o "$app/Contents/MacOS/G700Mac"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
