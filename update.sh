#!/usr/bin/env bash
# Actualizează llama.cpp (motorul modelului), Open WebUI și SearXNG.
#   ./update.sh            actualizează tot și repornește
#   ./update.sh --check    doar arată ce versiuni noi există
# Versiunea veche de llama.cpp rămâne în runtime/; revenire: șterge folderul nou din runtime/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
export PATH="$HOME/.docker/bin:$HOME/Applications/Docker.app/Contents/Resources/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"

CURRENT="$(ls -d runtime/llama-b* 2>/dev/null | sort -V | tail -1 | xargs basename 2>/dev/null || true)"
# ultimul build „bNNNN” cu binar pentru macOS arm64 (release-urile „vX.Y.Z” nu au binare macOS)
LATEST="$(curl -fsSL "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=20" | python3 -c '
import json, sys
for r in json.load(sys.stdin):
    if r["tag_name"].startswith("b") and any(a["name"].endswith("bin-macos-arm64.tar.gz") for a in r["assets"]):
        print(r["tag_name"]); break')"
if [[ -z "$LATEST" ]]; then
  echo "Nu pot afla ultima versiune llama.cpp (GitHub indisponibil sau limită de cereri)." >&2
  [[ "${1:-}" == "--check" ]] && exit 1
fi
echo "llama.cpp: instalat ${CURRENT#llama-}, ultimul ${LATEST:-necunoscut}"
[[ "${1:-}" == "--check" ]] && exit 0

if [[ -n "$LATEST" && "llama-$LATEST" != "$CURRENT" ]]; then
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  curl -fL --retry 3 -o "$TMP/l.tar.gz" \
    "https://github.com/ggml-org/llama.cpp/releases/download/$LATEST/llama-$LATEST-bin-macos-arm64.tar.gz"
  mkdir -p "$TMP/x" && tar -xzf "$TMP/l.tar.gz" -C "$TMP/x"
  NEW="$(find "$TMP/x" -name llama-server -type f | head -1)"
  # verifică că versiunea nouă pornește și are ce folosim (router, MTP)
  if [[ -n "$NEW" ]] && "$NEW" --help 2>&1 | grep -q -- "--models-preset" && "$NEW" --help 2>&1 | grep -q "draft-mtp"; then
    mv "$(dirname "$NEW")" "runtime/llama-$LATEST"
    echo "llama.cpp actualizat la $LATEST (vechiul $CURRENT rămâne pentru revenire)."
    # păstrează doar ultimele 2 versiuni
    ls -d runtime/llama-b* | sort -V | sed -e :a -e '$d;N;2,2ba' -e 'P;D' | xargs rm -rf 2>/dev/null || true
  else
    echo "Versiunea $LATEST nu trece verificarea; rămân pe $CURRENT."
  fi
fi

echo "Actualizez interfața și căutarea..."
docker compose pull open-webui searxng
./backup.sh
echo "Repornesc..."
./stop-chat.sh >/dev/null
./start-chat.sh --no-open
