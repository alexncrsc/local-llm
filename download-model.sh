#!/usr/bin/env bash
# Descarcă modelul de chat (Qwen3.8-27B abliterated, i1-IQ3_M) + modulul pentru imagini.
# Reia automat de unde a rămas dacă se întrerupe conexiunea.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$ROOT/models"

fetch() { # url target expected_size
  local url="$1" target="$2" size="$3"
  [[ -f "$target" ]] && return 0
  for i in $(seq 1 200); do
    curl --fail -L -sS -C - --speed-limit 50000 --speed-time 60 -o "$target.part" "$url"
    [[ -f "$target.part" && "$(stat -f %z "$target.part")" == "$size" ]] && { mv "$target.part" "$target"; echo "OK: $target"; return 0; }
    echo "reîncerc ($i)..."; sleep 10
  done
  echo "EȘEC: $target" >&2; return 1
}

BASE=https://huggingface.co/mradermacher
fetch "$BASE/Huihui-Qwen3.8-27B-abliterated-i1-GGUF/resolve/main/Huihui-Qwen3.8-27B-abliterated.i1-IQ3_M.gguf" \
      "$ROOT/models/Qwen3.8-27B-abliterated-i1-IQ3_M.gguf" 12768332192 || exit 1
fetch "$BASE/Huihui-Qwen3.8-27B-abliterated-GGUF/resolve/main/Huihui-Qwen3.8-27B-abliterated.mmproj-Q8_0.gguf" \
      "$ROOT/models/Qwen3.8-27B-abliterated-mmproj-Q8_0.gguf" 629247424 || exit 1
echo "Toate fișierele sunt descărcate."
