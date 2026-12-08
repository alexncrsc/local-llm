#!/usr/bin/env bash
# Instalează „Chat Rapid”: iconiță în bara de sus (pornește/oprește modelele)
# + fereastră de întrebări rapide deschisă cu ⌥Space (Option+Space).
# Rulează din nou după ce modifici quick/ ca să recompilezi.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Chat Rapid.app"
NAME="Chat Rapid"

if [[ "${1:-}" == "--remove" ]]; then
  osascript -e "tell application \"$NAME\" to quit" >/dev/null 2>&1 || true
  osascript -e "tell application \"System Events\" to delete login item \"$NAME\"" >/dev/null 2>&1 || true
  rm -rf "$APP"
  echo "Chat Rapid a fost dezinstalat."
  exit 0
fi

command -v swiftc >/dev/null || { echo "Lipsește swiftc. Rulează: xcode-select --install"; exit 1; }

osascript -e "tell application \"$NAME\" to quit" >/dev/null 2>&1 || true
pkill -x ChatRapid 2>/dev/null || true

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/logs"
echo "Compilez…"
swiftc -O -swift-version 5 "$ROOT/quick/QuickChat.swift" -o "$APP/Contents/MacOS/ChatRapid" \
  -framework Cocoa -framework WebKit -framework Carbon
cp "$ROOT/quick/index.html" "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>local.llm.chatrapid</string>
  <key>CFBundleExecutable</key><string>ChatRapid</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>LLMRoot</key><string>$ROOT</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST

codesign --force --deep -s - "$APP" >/dev/null 2>&1

# pornire automată la login
osascript >/dev/null 2>&1 <<OSA || true
tell application "System Events"
  if exists login item "$NAME" then delete login item "$NAME"
  make login item at end with properties {path:"$APP", hidden:true}
end tell
OSA

open "$APP"
echo "Gata. Iconița ✨ e în bara de sus, dreapta. Apasă ⌥Space (Option+Space) pentru întrebări rapide."
echo "Dezinstalare: ./install-quick.sh --remove"
