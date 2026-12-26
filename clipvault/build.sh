#!/bin/bash
# Builds "Clip Vault.app" in this folder.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product ClipVault
app="Clip Vault.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/ClipVault" "$app/Contents/MacOS/ClipVault"
swift Scripts/make-icon.swift .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Clip Vault</string>
<key>CFBundleDisplayName</key><string>Clip Vault</string>
<key>CFBundleIdentifier</key><string>com.clipvault.app</string>
<key>CFBundleExecutable</key><string>ClipVault</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign - "$app"
# The website serves this copy.
rm -f website/ClipVault.zip
ditto -c -k --keepParent "$app" website/ClipVault.zip
echo "Built $PWD/$app and website/ClipVault.zip"
