#!/usr/bin/env bash
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
[[ -f logs/llama-server.pid ]] && kill "$(cat logs/llama-server.pid)" 2>/dev/null && rm -f logs/llama-server.pid
docker compose stop open-webui >/dev/null 2>&1
echo "Oprit."
