#!/usr/bin/env bash
# Dezactivează pornirea automată la login (nu oprește chatul care rulează acum).
osascript -e 'tell application "System Events" to delete (every login item whose name is "Chat Local Autostart")' >/dev/null 2>&1 || true
rm -rf "$HOME/Applications/Chat Local Autostart.app"
echo "Pornire automată dezactivată."
