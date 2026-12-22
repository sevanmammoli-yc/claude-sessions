#!/bin/bash
# Compila Claude Sessions (Apple Silicon + Intel) e prepara dist/Claude-Sessions.zip.
# Sul tuo Mac la installa anche in ~/Applications (non su GitHub Actions, dove CI è impostata).
# VERSION=1.2.0 ./build.sh  sceglie il numero di versione.
set -euo pipefail
cd "$(dirname "$0")"

NAME="Claude Sessions"
APP="build/$NAME.app"
FLAGS=(-O -swift-version 5)
VERSION="${VERSION:-0.4.1}"
BUILD="${BUILD:-$(date +%Y%m%d%H%M)}"

rm -rf "$APP" && mkdir -p build dist "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
  xcrun swiftc "${FLAGS[@]}" -target $arch-apple-macos14 src/app/main.swift  -o build/ClaudeSessions-$arch
  xcrun swiftc "${FLAGS[@]}" -target $arch-apple-macos14 src/hook/main.swift -o build/cs-hook-$arch
done
lipo -create build/ClaudeSessions-arm64 build/ClaudeSessions-x86_64 -output "$APP/Contents/MacOS/ClaudeSessions"
lipo -create build/cs-hook-arm64        build/cs-hook-x86_64        -output "$APP/Contents/MacOS/cs-hook"
rm -f build/ClaudeSessions-* build/cs-hook-*   # gli intermedi senza icona confondono la ricerca del Finder
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp assets/sounds/*.wav "$APP/Contents/Resources/"   # modalità notte: si rigenerano con scripts/sounds.py

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Claude Sessions</string>
  <key>CFBundleDisplayName</key><string>Claude Sessions</string>
  <key>CFBundleIdentifier</key><string>app.claudesessions.overlay</string>
  <key>CFBundleExecutable</key><string>ClaudeSessions</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP/Contents/MacOS/cs-hook"
codesign --force --sign - "$APP"

# Pacchetto da condividere.
ZIP="dist/Claude-Sessions.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
echo "OK: $ZIP (versione $VERSION)"

# Installa per te (sostituisce la versione vecchia e la riapre).
if [ -z "${CI:-}" ]; then
  pkill -x ClaudeSessions 2>/dev/null || true
  rm -rf "$HOME/Applications/$NAME.app"
  ditto "$APP" "$HOME/Applications/$NAME.app"
  touch "$HOME/Applications/$NAME.app"   # così il Finder ricarica l'icona
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/$NAME.app" || true
  open "$HOME/Applications/$NAME.app"
  echo "Installata in ~/Applications/$NAME.app"
fi
