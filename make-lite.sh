#!/usr/bin/env bash
# Construiește „Chat Rapid Lite” (doar Gemini, fără modele locale) → dist/Chat-Rapid-Lite.zip
#   ./make-lite.sh             doar construiește
#   ./make-lite.sh --publish   și îl pune ca release pe GitHub (de acolo îl ia install-lite.sh)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
VERSION="1.0"; NAME="Chat Rapid Lite"
APP="$ROOT/dist/$NAME.app"; ZIP="$ROOT/dist/Chat-Rapid-Lite.zip"
rm -rf "$APP" "$ZIP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "Compilez…"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 "$ROOT/quick/QuickChat.swift" -o "$APP/Contents/MacOS/ChatRapidLite" \
  -framework Cocoa -framework WebKit -framework Carbon -framework PDFKit -framework AVFoundation -framework UserNotifications \
  -framework ScreenCaptureKit -framework Vision -framework EventKit -suppress-warnings
strip -S -x "$APP/Contents/MacOS/ChatRapidLite"          # fără căile de pe Mac-ul pe care s-a compilat
sed 's/<html lang="en">/<html lang="en" data-lite="1">/' "$ROOT/quick/index.html" > "$APP/Contents/Resources/index.html"
grep -q 'data-lite="1">' "$APP/Contents/Resources/index.html"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>local.llm.chatrapid.lite</string>
  <key>CFBundleExecutable</key><string>ChatRapidLite</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>ChatRapidLite</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
  <key>NSAppleEventsUsageDescription</key><string>To see which page is open in your browser, so you can add it to your question.</string>
</dict></plist>
PLIST
source "$ROOT/tools/sign.sh"
sign_app || { echo "Certificatul local nu merge: semnătură ad-hoc."; codesign --force --deep -s - "$APP"; }
codesign --verify --deep --strict "$APP"
if grep -rqa "$HOME" "$APP"; then echo "Eroare: aplicația conține căi de pe acest Mac." >&2; exit 1; fi
ditto -c -k --keepParent "$APP" "$ZIP"
echo "Gata: $ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"
if [[ "${1:-}" == "--publish" ]]; then
  # alt certificat (sau semnătură ad-hoc) = toți cei care au instalat-o pierd permisiunile la actualizare
  codesign -d -r- "$APP" 2>&1 | grep -q 058b2251066f6c26041357e3f7d027b14f80bf09 ||
    { echo "Nu public: aplicația nu e semnată cu certificatul versiunilor de până acum (runtime/chatrapid.keychain-db)." >&2; exit 1; }
  TAG="lite-v$VERSION"
  if gh release view "$TAG" >/dev/null 2>&1; then gh release upload "$TAG" "$ZIP" --clobber
  else gh release create "$TAG" "$ZIP" --target main --title "Chat Rapid Lite $VERSION" --notes "Gemini-only menu bar chat for Apple Silicon Macs (macOS 14+), no local models. Install: see the README."; fi
fi
