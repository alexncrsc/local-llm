#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
MODEL="${MODEL_PATH:-$ROOT/models/Qwen3.5-9B-abliterated-Q6_K.gguf}"
CTX_SIZE="${CTX_SIZE:-120000}"
PORT="${PORT:-8080}"

LOCAL_SERVER="$(find "$ROOT/runtime" -type f -name llama-server -perm -111 -print -quit 2>/dev/null || true)"
SERVER_BIN="${LLAMA_SERVER_BIN:-${LOCAL_SERVER:-}}"
if [[ -z "$SERVER_BIN" ]] && command -v llama-server >/dev/null 2>&1; then
  SERVER_BIN="$(command -v llama-server)"
fi
if [[ -z "$SERVER_BIN" ]]; then
  echo "llama-server not found. Run ./install.sh to install the local Apple Silicon binary." >&2
  exit 1
fi
if [[ ! -f "$MODEL" ]]; then
  echo "Model not found: $MODEL" >&2
  echo "Put the Q6_K GGUF in local-llm/models or set MODEL_PATH=/absolute/model.gguf" >&2
  exit 1
fi

# Apple Silicon: -ngl 999 offloads all supported layers to Metal. KV cache quantization
# keeps the 16k context comfortable in 24 GB unified memory.
exec "$SERVER_BIN" \
  --model "$MODEL" \
  --host 127.0.0.1 --port "$PORT" \
  --ctx-size "$CTX_SIZE" \
  --n-gpu-layers 999 \
  --flash-attn on \
  --cache-type-k q8_0 --cache-type-v q8_0 \
  --jinja --parallel 1 \
  --reasoning-budget 256 --reasoning-effort low
