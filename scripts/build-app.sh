#!/bin/sh
# Builds build/Chirayomi.app. Set SIGN_IDENTITY to sign it with a certificate; otherwise it's signed ad hoc,
# and macOS asks for the Screen Recording permission again after each build.
set -e
cd "$(dirname "$0")/.."
version="${VERSION:-0.1.0}"
swift build -c release --product Chirayomi
app=build/Chirayomi.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Chirayomi" "$app/Contents/MacOS/"
cp LICENSE "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.htgylzhq.chirayomi</string>
<key>CFBundleName</key><string>Chirayomi</string>
<key>CFBundleExecutable</key><string>Chirayomi</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
echo "$app"
