#!/usr/bin/env bash
# Scrie presetările routerului de modele (llama-server --models-preset), doar pentru modelele de pe disc.
# Folosit de start-chat.sh (→ logs/models.ini) și de tools/eval-models.py.
#   CTX_SIZE=65536 ./models-ini.sh     context mai lung (mai multă memorie)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
M="$ROOT/models"
CTX_SIZE="${CTX_SIZE:-32768}"

cat <<INI
# Generat de models-ini.sh. Nu edita: modifică models-ini.sh.
[*]
ctx-size = $CTX_SIZE
n-gpu-layers = 999
flash-attn = on
cache-type-k = q8_0
cache-type-v = q8_0
jinja = true
parallel = 1
reasoning = off
temp = 0.7
top-p = 0.8
top-k = 20
min-p = 0
# puncte de reluare a conversației: ~50 MB unul la 9B, ~150 MB la 27B; implicit 32 + 8 GB de cache, prea mult pe 24 GB
ctx-checkpoints = 6
cache-ram = 3072
INI

# section id model [mmproj] [extra lines…]
section() {
  local id="$1" model="$2" mmproj="${3:-}"; shift 3 || shift $#
  [[ -f "$model" ]] || return 0
  echo; echo "[$id]"; echo "model = $model"
  [[ -n "$mmproj" && -f "$mmproj" ]] && echo "mmproj = $mmproj"
  for l in "$@"; do echo "$l"; done
}

# rapid: Qwen3.5-9B (și imagini, cu mmproj)
section qwen-9b "$M/Qwen3.5-9B-abliterated-Q6_K.gguf" "$M/Qwen3.5-9B-abliterated-mmproj-Q8_0.gguf"
# rapid, alternativă: Ornith-1.5-9B (Qwen3.5-9B antrenat în plus cu RL)
section ornith-9b "$M/Ornith-1.5-9B-abliterated-Q6_K.gguf" "$M/Ornith-1.5-9B-abliterated-mmproj-Q8_0.gguf"
# deștept: Inkling-2-Mini (MoE 26B, 3.4B active); samplingul recomandat de producător
section inkling "$M/Inkling-2-Mini-abliterated-i1-IQ3_M.gguf" "$M/Inkling-2-Mini-mmproj-BF16.gguf" \
  "temp = 1.0" "top-p = 1.0" "top-k = 0"
# deștept: Qwen3.8-27B; MTP = modelul își ghicește singur următorii tokeni → ~1.5x mai rapid, aceeași calitate
section qwen-27b "$M/Qwen3.8-27B-abliterated-i1-IQ3_M.gguf" "$M/Qwen3.8-27B-abliterated-mmproj-Q8_0.gguf" \
  "spec-type = draft-mtp" "spec-draft-n-max = 4"
