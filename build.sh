#!/bin/zsh
# Builds Better Pace.app into ./build and (with --install) copies it to /Applications.
set -e
cd "${0:A:h}"
swift build -c release
APP="build/Better Pace.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Pace "$APP/Contents/MacOS/Pace"
cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# DoBetter house look: the real logo and the Sora type.
cp Resources/DoBetterLogo-light.png Resources/DoBetterLogo-dark.png "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/Fonts"
cp Resources/Fonts/Sora-*.ttf "$APP/Contents/Resources/Fonts/"
# Stable local signature so macOS remembers the mic/speech permission across rebuilds.
# Falls back to ad-hoc signing ("-") when that identity is not installed; macOS may then ask for mic/speech permission again after each rebuild.
SIGN_ID="Notetaker Local Signing"
security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_ID" || SIGN_ID="-"
codesign --force --sign "$SIGN_ID" --identifier com.chriscordon.pace "$APP"
if [[ "$1" == "--install" ]]; then
  rm -rf "/Applications/Better Pace.app"
  cp -R "$APP" "/Applications/Better Pace.app"
  echo "Installed /Applications/Better Pace.app"
fi
