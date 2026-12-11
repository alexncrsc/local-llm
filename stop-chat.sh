#!/usr/bin/env bash
# Oprește serverul de modele (eliberează memoria) și interfața.
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
export PATH="$HOME/.docker/bin:$HOME/Applications/Docker.app/Contents/Resources/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"
if [[ -f logs/llama-server.pid ]]; then
  PID="$(cat logs/llama-server.pid)"
  # PID-ul poate fi refolosit de alt program după repornire: verifică întâi că e llama-server
  [[ "$(ps -p "$PID" -o comm= 2>/dev/null)" == *llama-server ]] && kill "$PID" 2>/dev/null
  rm -f logs/llama-server.pid
fi
# procesele-copil ale routerului (câte unul per model încărcat)
pkill -f "$ROOT/runtime/llama-b.*/llama-server" 2>/dev/null
docker compose stop open-webui >/dev/null 2>&1
echo "Oprit."
