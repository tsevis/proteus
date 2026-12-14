#!/bin/zsh
# Builds Proteus.app next to this script.
set -euo pipefail
cd "${0:A:h}"

# The version is kept in VERSION; the build number is the commit count, so
# it rises with every commit and is never edited by hand.
VERSION=$(<VERSION)
[[ "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "error: VERSION must read like 1.2.3" >&2; exit 1; }
BUILD=$(git rev-list --count HEAD)

swift build -c release
APP="Proteus.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Proteus "$APP/Contents/MacOS/"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns Resources/TVDLogo.pdf Resources/SplashArt.jpg "$APP/Contents/Resources/"
cp -R Resources/Localization/*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Proteus</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key>
    <array><string>en</string><string>el</string><string>it</string><string>de</string><string>uk</string></array>
    <key>CFBundleIdentifier</key><string>com.tsevis.proteus</string>
    <key>CFBundleExecutable</key><string>Proteus</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleDocumentTypes</key>
    <array><dict>
        <key>CFBundleTypeName</key><string>Folder</string>
        <key>CFBundleTypeRole</key><string>Viewer</string>
        <key>LSHandlerRank</key><string>None</string>
        <key>LSItemContentTypes</key><array><string>public.folder</string></array>
    </dict></array>
    <key>NSServices</key>
    <array><dict>
        <key>NSMenuItem</key><dict><key>default</key><string>Rename with Proteus</string></dict>
        <key>NSMessage</key><string>openInProteus</string>
        <key>NSPortName</key><string>Proteus</string>
        <key>NSRequiredContext</key><dict/>
        <key>NSSendFileTypes</key><array><string>public.folder</string></array>
    </dict></array>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $PWD/$APP ($VERSION, build $BUILD)"
