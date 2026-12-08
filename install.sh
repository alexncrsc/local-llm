#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"

SERVER_DIR="$ROOT/runtime/llama-b13070"
SERVER_TARBALL="https://github.com/ggml-org/llama.cpp/releases/download/b13070/llama-b13070-bin-macos-arm64.tar.gz"

# Use the official prebuilt Metal binary locally: no Homebrew or administrator access.
if [[ ! -x "$SERVER_DIR/llama-server" ]]; then
  mkdir -p "$ROOT/runtime"
  TEMP_ARCHIVE="$(mktemp -t llama-macos-arm64.XXXXXX)"
  trap 'rm -f "$TEMP_ARCHIVE"' EXIT
  curl --fail --location --retry 3 --output "$TEMP_ARCHIVE" "$SERVER_TARBALL"
  tar -xzf "$TEMP_ARCHIVE" -C "$ROOT/runtime"
fi
python3 -m venv "$ROOT/.venv"
"$ROOT/.venv/bin/pip" install --upgrade pip
"$ROOT/.venv/bin/pip" install -r "$ROOT/requirements.txt"
[[ -f "$ROOT/.env" ]] || cp "$ROOT/.env.example" "$ROOT/.env"
if [[ ! -f "$ROOT/searxng/settings.yml" ]]; then
  sed "s/CHANGE_ME/$(openssl rand -hex 32)/" "$ROOT/searxng/settings.example.yml" > "$ROOT/searxng/settings.yml"
fi
echo "Installed local llama.cpp with Metal support and Python dependencies. Add a search provider to $ROOT/.env, put the GGUF in $ROOT/models, then run ./start-server.sh."
