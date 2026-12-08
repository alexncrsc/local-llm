#!/usr/bin/env bash
# Pornește modelul local + interfața de chat (Open WebUI) și deschide browserul.
#   ./start-chat.sh                      model implicit (Qwen3.8-27B abliterated)
#   MODEL=9b ./start-chat.sh             modelul mic, mai rapid (Qwen3.5-9B)
#   CTX_SIZE=16384 ./start-chat.sh       mai puțină memorie (context mai scurt)
#   MODEL_PATH=/cale/model.gguf ./start-chat.sh   orice alt GGUF
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

BIG="$ROOT/models/Qwen3.8-27B-abliterated-i1-IQ3_M.gguf"
BIG_MMPROJ="$ROOT/models/Qwen3.8-27B-abliterated-mmproj-Q8_0.gguf"
SMALL="$ROOT/models/Qwen3.5-9B-abliterated-Q6_K.gguf"

if [[ -n "${MODEL_PATH:-}" ]]; then
  MODEL="$MODEL_PATH"; MMPROJ="${MMPROJ_PATH:-}"
elif [[ "${MODEL:-}" == "9b" || ! -f "$BIG" ]]; then
  [[ -f "$BIG" ]] || echo "Modelul mare nu e descărcat încă (./download-model.sh); folosesc 9B."
  MODEL="$SMALL"; MMPROJ=""
else
  MODEL="$BIG"; MMPROJ="$BIG_MMPROJ"
fi
CTX_SIZE="${CTX_SIZE:-32768}"
PORT=8080
SERVER_BIN="$(ls -d "$ROOT"/runtime/llama-b*/llama-server 2>/dev/null | sort -V | tail -1)"

[[ -x "$SERVER_BIN" ]] || { echo "llama-server lipsește: rulează ./install.sh" >&2; exit 1; }
[[ -f "$MODEL" ]] || { echo "Modelul lipsește: $MODEL (rulează ./download-model.sh)" >&2; exit 1; }
mkdir -p "$ROOT/logs"

# 1) Docker (pentru interfață)
if ! docker info >/dev/null 2>&1; then
  echo "Pornesc Docker Desktop..."
  open -a Docker
  until docker info >/dev/null 2>&1; do sleep 2; done
fi
docker compose up -d open-webui searxng

# 2) Serverul modelului (dacă nu rulează deja)
if ! curl -sf "http://127.0.0.1:$PORT/health" >/dev/null; then
  echo "Încarc modelul $(basename "$MODEL") ..."
  EXTRA=()
  [[ -n "$MMPROJ" && -f "$MMPROJ" ]] && EXTRA+=(--mmproj "$MMPROJ")   # suport imagini
  # --reasoning off: răspunde direct; butonul „Gândire” din interfață îl pornește per mesaj.
  nohup "$SERVER_BIN" \
    --model "$MODEL" --alias local-uncensored ${EXTRA[@]+"${EXTRA[@]}"} \
    --host 127.0.0.1 --port "$PORT" \
    --ctx-size "$CTX_SIZE" --n-gpu-layers 999 --flash-attn on \
    --cache-type-k q8_0 --cache-type-v q8_0 \
    --jinja --parallel 1 --reasoning off \
    --temp 0.7 --top-p 0.8 --top-k 20 --min-p 0 \
    > "$ROOT/logs/llama-server.log" 2>&1 &
  echo $! > "$ROOT/logs/llama-server.pid"
  until curl -sf "http://127.0.0.1:$PORT/health" >/dev/null; do
    kill -0 "$(cat "$ROOT/logs/llama-server.pid")" 2>/dev/null || { echo "Serverul a căzut, vezi logs/llama-server.log" >&2; exit 1; }
    sleep 2
  done
fi

# 3) Așteaptă interfața, aplică personajele și deschide browserul
echo "Aștept interfața..."
until curl -sf http://127.0.0.1:3000/health >/dev/null; do sleep 2; done
python3 "$ROOT/src/setup_webui.py" >/dev/null || echo "Avertisment: nu am putut configura personajele."
open http://localhost:3000
echo "Gata: http://localhost:3000   (oprire: ./stop-chat.sh)"
