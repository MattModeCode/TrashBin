#!/bin/bash
# Builds dist/TrashBin.app. Add --dmg to also make the disk image for a release.
# SIGN_ID picks a signing certificate; without one the app is signed for local use only.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64 --arch x86_64
products=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)

app=dist/TrashBin.app
rm -rf dist
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$products/TrashBin" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign "${SIGN_ID:--}" "$app"
codesign --verify --strict "$app"

if [[ "${1:-}" == "--dmg" ]]; then
    version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
    staging=$(mktemp -d)
    cp -R "$app" "$staging/"
    ln -s /Applications "$staging/Applications"
    hdiutil create -quiet -volname TrashBin -srcfolder "$staging" -format UDZO "dist/TrashBin-$version.dmg"
    rm -rf "$staging"
fi
ls -d dist/*
