#!/usr/bin/env bash
# Pornește chatul automat la login (fără să deschidă browserul).
# Modelul nu ocupă memorie până nu scrii primul mesaj (și o eliberează după 15 min de pauză).
# Creează ~/Applications/Chat Local Autostart.app și o adaugă la Login Items.
# La prima rulare macOS întreabă dacă aplicația poate accesa folderul Documente: alege „Permite”.
# Dezactivare: ./uninstall-autostart.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Chat Local Autostart.app"
mkdir -p "$HOME/Applications" "$ROOT/logs"
rm -rf "$APP"
osacompile -o "$APP" -e "do shell script \"cd '$ROOT' && NO_PRELOAD=1 /bin/bash ./start-chat.sh --no-open >> logs/autostart.log 2>&1\""
# fără iconiță în Dock cât rulează
defaults write "$APP/Contents/Info" LSUIElement -bool true
codesign --force --deep -s - "$APP" 2>/dev/null   # re-semnează după modificarea Info.plist
osascript -e "tell application \"System Events\" to delete (every login item whose name is \"Chat Local Autostart\")" >/dev/null 2>&1 || true
osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$APP\", hidden:true}" >/dev/null
echo "Pornire automată activată ($APP)."
echo "Pornesc acum o dată ca test; dacă macOS întreabă de acces la Documente, alege „Permite”."
open "$APP"
