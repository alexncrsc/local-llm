#!/usr/bin/env bash
# Descarcă modelele de chat. Reia automat de unde a rămas dacă se întrerupe conexiunea.
#   ./download-model.sh        modelul mare: Qwen3.8-27B abliterated i1-IQ3_M (~12.8 GB) + imagini (~0.6 GB)
#   ./download-model.sh 9b     modelul mic, rapid: Qwen3.5-9B abliterated Q6_K (~7.4 GB)
#   ./download-model.sh all    amândouă
set -uo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$ROOT/models"

fetch() { # url target expected_size
  local url="$1" target="$2" size="$3"
  [[ -f "$target" ]] && return 0
  for i in $(seq 1 200); do
    # parțial corupt (mai mare decât fișierul complet): începe de la zero
    [[ -f "$target.part" ]] && (( $(stat -f %z "$target.part") > size )) && rm -f "$target.part"
    curl --fail -L -sS -C - --speed-limit 50000 --speed-time 60 -o "$target.part" "$url"
    [[ -f "$target.part" && "$(stat -f %z "$target.part")" == "$size" ]] && { mv "$target.part" "$target"; echo "OK: $target"; return 0; }
    echo "reîncerc ($i)..."; sleep 10
  done
  echo "EȘEC: $target" >&2; return 1
}

BASE=https://huggingface.co/mradermacher
WHAT="${1:-27b}"
if [[ "$WHAT" == "9b" || "$WHAT" == "all" ]]; then
  fetch "$BASE/Huihui-Qwen3.5-9B-abliterated-GGUF/resolve/main/Huihui-Qwen3.5-9B-abliterated.Q6_K.gguf" \
        "$ROOT/models/Qwen3.5-9B-abliterated-Q6_K.gguf" 7359260032 || exit 1
  [[ "$WHAT" == "9b" ]] && { echo "Gata."; exit 0; }
fi
fetch "$BASE/Huihui-Qwen3.8-27B-abliterated-i1-GGUF/resolve/main/Huihui-Qwen3.8-27B-abliterated.i1-IQ3_M.gguf" \
      "$ROOT/models/Qwen3.8-27B-abliterated-i1-IQ3_M.gguf" 12768332192 || exit 1
fetch "$BASE/Huihui-Qwen3.8-27B-abliterated-GGUF/resolve/main/Huihui-Qwen3.8-27B-abliterated.mmproj-Q8_0.gguf" \
      "$ROOT/models/Qwen3.8-27B-abliterated-mmproj-Q8_0.gguf" 629247424 || exit 1
echo "Toate fișierele sunt descărcate."
