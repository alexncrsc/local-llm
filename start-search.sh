#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DOCKER_BIN="${DOCKER_BIN:-}"
if [[ -z "$DOCKER_BIN" ]] && command -v docker >/dev/null 2>&1; then
  DOCKER_BIN="$(command -v docker)"
fi
if [[ -z "$DOCKER_BIN" && -x "$HOME/Applications/Docker.app/Contents/Resources/bin/docker" ]]; then
  DOCKER_BIN="$HOME/Applications/Docker.app/Contents/Resources/bin/docker"
  export PATH="$HOME/Applications/Docker.app/Contents/Resources/bin:$PATH"
fi
if [[ -z "$DOCKER_BIN" ]]; then
  echo "Docker Desktop is not installed. Start or reinstall it, then retry." >&2
  exit 1
fi
"$DOCKER_BIN" compose -f "$ROOT/docker-compose.yml" up -d
echo "SearXNG is available at http://127.0.0.1:8081"
