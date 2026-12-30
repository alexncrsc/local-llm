#!/usr/bin/env bash
# Chat Rapid Lite: install or update (Apple Silicon, macOS 14 or newer)
#   curl -fsSL https://raw.githubusercontent.com/alexncrsc/local-llm/main/install-lite.sh | bash
# Uninstall: the same command, ending in  | bash -s -- --remove
set -euo pipefail
main() {
  local NAME="Chat Rapid Lite" ID="local.llm.chatrapid.lite"
  local DIR="${LITE_DIR:-$HOME/Applications}" AGENT="$HOME/Library/LaunchAgents/local.llm.chatrapid.lite.plist"
  local APP="$DIR/$NAME.app"
  local URL="${LITE_URL:-https://github.com/alexncrsc/local-llm/releases/latest/download/Chat-Rapid-Lite.zip}"
  if [[ "${1:-}" == "--remove" ]]; then
    pkill -x ChatRapidLite 2>/dev/null || true
    rm -rf "$APP"; rm -f "$AGENT"
    echo "Removed. Your key and chats are still in: ~/Library/Application Support/$NAME"
    return
  fi
  [[ "$(uname -m)" == arm64 ]] || { echo "This app needs an Apple Silicon Mac (M1 or newer)." >&2; exit 1; }
  (( $(sw_vers -productVersion | cut -d. -f1) >= 14 )) || { echo "This app needs macOS 14 or newer." >&2; exit 1; }
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  echo "Downloading…"
  curl -fL --progress-bar "$URL" -o "$TMP/app.zip"
  ditto -x -k "$TMP/app.zip" "$TMP/new"
  codesign --verify --deep --strict "$TMP/new/$NAME.app" || { echo "The download is damaged. Try again." >&2; exit 1; }
  if pkill -x ChatRapidLite 2>/dev/null; then          # an update: wait until the old one is really closed
    for _ in $(seq 1 50); do pgrep -x ChatRapidLite >/dev/null || break; sleep 0.1; done
  fi
  mkdir -p "$DIR"; rm -rf "$APP"; mv "$TMP/new/$NAME.app" "$APP"
  if [[ -z "${LITE_NO_START:-}" ]]; then
    # starts by itself at login
    mkdir -p "$(dirname "$AGENT")"
    cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$ID</string>
  <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-g</string><string>$APP</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
    open "$APP"
  fi
  echo "Done. Press Option+Space, then paste your free Google key (https://aistudio.google.com/apikey)."
}
main "$@"
