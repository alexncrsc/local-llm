#!/usr/bin/env bash
# Oprește serverul de modele (eliberează memoria) și interfața.
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
export PATH="/usr/local/bin:/opt/homebrew/bin:$PATH"
if [[ -f logs/llama-server.pid ]]; then
  kill "$(cat logs/llama-server.pid)" 2>/dev/null
  rm -f logs/llama-server.pid
fi
# procesele-copil ale routerului (câte unul per model încărcat)
pkill -f "$ROOT/runtime/llama-b.*/llama-server" 2>/dev/null
docker compose stop open-webui >/dev/null 2>&1
echo "Oprit."
