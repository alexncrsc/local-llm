#!/usr/bin/env bash
# Descarcă modelele de chat. Reia automat de unde a rămas dacă se întrerupe conexiunea.
#   ./download-model.sh            modelul mare: Qwen3.8-27B abliterated i1-IQ3_M (~12.8 GB) + imagini (~0.6 GB)
#   ./download-model.sh 9b         modelul mic, rapid: Qwen3.5-9B abliterated Q6_K (~7.4 GB) + imagini (~0.6 GB)
#   ./download-model.sh embed      EmbeddingGemma-2 (~0.3 GB), pentru căutarea după sens în istoric
#   ./download-model.sh all        modelele folosite de aplicație (9B, 27B, embed)
# Testate în dec. 2026 și nefolosite (pe M4 Pro 24 GB, tools/eval-models.py); doar la cerere:
#   ./download-model.sh inkling    Inkling-2-Mini abliterated i1-IQ3_M (MoE, ~12.9 GB): mai lent decât 27B la noi, crește swap-ul
#   ./download-model.sh ornith     Ornith-1.5-9B abliterated Q6_K (~7.4 GB): mai bun la logică, mai slab la română decât 9B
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

HF=https://huggingface.co
M=$HF/mradermacher
WHAT="${1:-27b}"
want() { [[ "$WHAT" == "$1" || "$WHAT" == all ]]; }
ok=0
if want 9b || [[ "$WHAT" == vision9b ]]; then ok=1
  [[ "$WHAT" == vision9b ]] || fetch "$M/Huihui-Qwen3.5-9B-abliterated-GGUF/resolve/main/Huihui-Qwen3.5-9B-abliterated.Q6_K.gguf" \
        "$ROOT/models/Qwen3.5-9B-abliterated-Q6_K.gguf" 7359260032 || exit 1
  fetch "$M/Huihui-Qwen3.5-9B-abliterated-GGUF/resolve/main/Huihui-Qwen3.5-9B-abliterated.mmproj-Q8_0.gguf" \
        "$ROOT/models/Qwen3.5-9B-abliterated-mmproj-Q8_0.gguf" 624229760 || exit 1
fi
if want 27b; then ok=1
  fetch "$M/Huihui-Qwen3.8-27B-abliterated-i1-GGUF/resolve/main/Huihui-Qwen3.8-27B-abliterated.i1-IQ3_M.gguf" \
        "$ROOT/models/Qwen3.8-27B-abliterated-i1-IQ3_M.gguf" 12768332192 || exit 1
  fetch "$M/Huihui-Qwen3.8-27B-abliterated-GGUF/resolve/main/Huihui-Qwen3.8-27B-abliterated.mmproj-Q8_0.gguf" \
        "$ROOT/models/Qwen3.8-27B-abliterated-mmproj-Q8_0.gguf" 629247424 || exit 1
fi
if [[ "$WHAT" == inkling ]]; then ok=1
  fetch "$M/Huihui-Inkling-2-Mini-abliterated-i1-GGUF/resolve/main/Huihui-Inkling-2-Mini-abliterated.i1-IQ3_M.gguf" \
        "$ROOT/models/Inkling-2-Mini-abliterated-i1-IQ3_M.gguf" 12894497440 || exit 1
  fetch "$HF/huihui-ai/Huihui-Inkling-2-Mini-abliterated-GGUF/resolve/main/ggml-org/mmproj-Inkling-2-Mini-BF16.gguf" \
        "$ROOT/models/Inkling-2-Mini-mmproj-BF16.gguf" 641805984 || exit 1
fi
if [[ "$WHAT" == ornith ]]; then ok=1
  fetch "$M/Huihui-Ornith-1.5-9B-abliterated-GGUF/resolve/main/Huihui-Ornith-1.5-9B-abliterated.Q6_K.gguf" \
        "$ROOT/models/Ornith-1.5-9B-abliterated-Q6_K.gguf" 7359260096 || exit 1
  fetch "$M/Huihui-Ornith-1.5-9B-abliterated-GGUF/resolve/main/Huihui-Ornith-1.5-9B-abliterated.mmproj-Q8_0.gguf" \
        "$ROOT/models/Ornith-1.5-9B-abliterated-mmproj-Q8_0.gguf" 624229824 || exit 1
fi
if want embed; then ok=1
  fetch "$HF/ggml-org/embeddinggemma-2-GGUF/resolve/main/embeddinggemma-2-Q8_0.gguf" \
        "$ROOT/models/embeddinggemma-2-Q8_0.gguf" 309855456 || exit 1
fi
(( ok )) || { echo "Necunoscut: $WHAT (alege: 27b, 9b, inkling, ornith, embed, all)" >&2; exit 1; }
echo "Gata."
