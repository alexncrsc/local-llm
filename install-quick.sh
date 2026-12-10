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

# dictare: Whisper local (mlx-whisper) într-un venv separat + modelul large-v3-turbo (~1.6 GB)
if [[ "${1:-}" == "--voice" ]]; then
  VENV="$ROOT/runtime/whisper-venv"
  [[ -x "$VENV/bin/python" ]] || python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q --upgrade pip
  "$VENV/bin/pip" install -q mlx-whisper
  echo "Descarc modelul Whisper (o singură dată, ~1.6 GB)…"
  "$VENV/bin/python" -c "from huggingface_hub import snapshot_download; snapshot_download('mlx-community/whisper-large-v3-turbo')"
  echo "Dictarea e gata: în Chat Rapid ține apăsat ⌥ (Option) sau apasă 🎤."
  exit 0
fi

command -v swiftc >/dev/null || { echo "Lipsește swiftc. Rulează: xcode-select --install"; exit 1; }

osascript -e "tell application \"$NAME\" to quit" >/dev/null 2>&1 || true
pkill -x ChatRapid 2>/dev/null || true
pkill -f "embeddinggemma-2-Q8_0.gguf --embedding" 2>/dev/null || true   # căutarea după sens în istoric: pornește din nou la nevoie

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/logs"
echo "Compilez…"
swiftc -O -swift-version 5 "$ROOT/quick/QuickChat.swift" -o "$APP/Contents/MacOS/ChatRapid" \
  -framework Cocoa -framework WebKit -framework Carbon -framework PDFKit -framework AVFoundation -framework UserNotifications -framework ScreenCaptureKit -framework Vision -framework EventKit -lsqlite3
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
  <key>CFBundleShortVersionString</key><string>3.0</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>LLMRoot</key><string>$ROOT</string>
  <key>NSAppleEventsUsageDescription</key><string>Ca să vadă pagina deschisă în browser (adresa tabului curent), când întrebi despre ea.</string>
  <key>NSCalendarsWriteOnlyAccessUsageDescription</key><string>Ca să adauge în calendar evenimentul pe care îl confirmi în chat. Chat Rapid doar adaugă, nu îți citește calendarul.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Ca să adauge în Reminders sarcinile pe care le confirmi în chat (de exemplu, cele dintr-o ședință). Citește doar numele listelor, ca să alegi unde le pui.</string>
  <key>NSMicrophoneUsageDescription</key><string>Pentru dictare: vocea e transcrisă local, pe Mac, cu Whisper.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST

# Semnătură cu un certificat local stabil („Chat Rapid Local”, într-un keychain separat din runtime/):
# macOS leagă permisiunile (Accessibility, microfon) de certificat, nu de binar, așa că
# nu mai trebuie reaprobate după fiecare recompilare. Dacă nu merge, semnătură ad-hoc.
sign_app() {
  local ID="Chat Rapid Local" KC="$ROOT/runtime/chatrapid.keychain-db" PWF="$ROOT/runtime/chatrapid.keychain-pass"
  if [[ ! -f "$KC" ]]; then
    mkdir -p "$ROOT/runtime"
    ( umask 077; openssl rand -hex 24 > "$PWF" )
    local W; W="$(mktemp -d)"
    cat > "$W/c.cnf" <<CNF
[req]
distinguished_name=dn
prompt=no
x509_extensions=ext
[dn]
CN=$ID
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$W/c.cnf" -keyout "$W/k.pem" -out "$W/c.pem" 2>/dev/null &&
    openssl pkcs12 -export -inkey "$W/k.pem" -in "$W/c.pem" -out "$W/c.p12" -passout pass:x -name "$ID" &&
    security create-keychain -p "$(cat "$PWF")" "$KC" &&
    security set-keychain-settings "$KC" &&
    security unlock-keychain -p "$(cat "$PWF")" "$KC" &&
    security import "$W/c.p12" -k "$KC" -P x -T /usr/bin/codesign >/dev/null &&
    security set-key-partition-list -S apple-tool:,apple: -s -k "$(cat "$PWF")" "$KC" >/dev/null
    local rc=$?
    rm -rf "$W"
    [[ $rc == 0 ]] || { rm -f "$KC" "$PWF"; return 1; }
    echo "Am creat certificatul local „${ID}” (o singură dată): aprobă încă o dată Accessibility și microfonul."
  fi
  security unlock-keychain -p "$(cat "$PWF")" "$KC" || return 1
  # codesign caută identitatea doar în keychain-urile din listă: îl adăugăm temporar, apoi refacem lista
  local saved=()
  while IFS= read -r k; do k="${k//\"/}"; k="${k#"${k%%[![:space:]]*}"}"; [[ -n "$k" ]] && saved+=("$k"); done \
    < <(security list-keychains -d user)
  security list-keychains -d user -s "${saved[@]}" "$KC"
  codesign --force --deep --keychain "$KC" -s "$ID" "$APP" >/dev/null 2>&1
  local rc=$?
  security list-keychains -d user -s "${saved[@]}"
  return $rc
}
sign_app || { echo "Atenție: semnarea cu certificatul local a eșuat, folosesc semnătură ad-hoc."; codesign --force --deep -s - "$APP" >/dev/null 2>&1; }

# pornire automată la login
osascript >/dev/null 2>&1 <<OSA || true
tell application "System Events"
  if exists login item "$NAME" then delete login item "$NAME"
  make login item at end with properties {path:"$APP", hidden:true}
end tell
OSA

open "$APP"
echo "Gata. Iconița ✨ e în bara de sus, dreapta. Apasă ⌥Space (Option+Space) pentru întrebări rapide."
[[ -x "$ROOT/runtime/whisper-venv/bin/python" ]] || echo "Pentru dictare (opțional): ./install-quick.sh --voice"
echo "Dezinstalare: ./install-quick.sh --remove"
