#!/usr/bin/env bash
# Pornește serverul de modele + interfața de chat (Open WebUI) și deschide browserul.
#
#   ./start-chat.sh                  pornește tot; în interfață alegi modelul (27B sau 9B)
#   MODEL=9b ./start-chat.sh         pre-încarcă modelul mic (altfel se pre-încarcă 27B)
#   CTX_SIZE=65536 ./start-chat.sh   context mai lung (mai multă memorie)
#   IDLE_MIN=30 ./start-chat.sh      după câte minute fără mesaje se eliberează memoria (implicit 15)
#   ./start-chat.sh --no-open        nu deschide browserul (folosit la pornirea automată)
#
# Un singur model stă în memorie la un moment dat. Când alegi alt model în interfață,
# primul e descărcat automat. După IDLE_MIN minute fără mesaje, modelul eliberează memoria
# și se reîncarcă singur (~3 s) la următorul mesaj.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

OPEN_BROWSER=1
[[ "${1:-}" == "--no-open" ]] && OPEN_BROWSER=0

BIG="$ROOT/models/Qwen3.8-27B-abliterated-i1-IQ3_M.gguf"
BIG_MMPROJ="$ROOT/models/Qwen3.8-27B-abliterated-mmproj-Q8_0.gguf"
SMALL="$ROOT/models/Qwen3.5-9B-abliterated-Q6_K.gguf"
CTX_SIZE="${CTX_SIZE:-32768}"
IDLE_MIN="${IDLE_MIN:-15}"
PORT=8080
PRESETS="$ROOT/logs/models.ini"
SERVER_BIN="$(ls -d "$ROOT"/runtime/llama-b*/llama-server 2>/dev/null | sort -V | tail -1)"
export PATH="/usr/local/bin:/opt/homebrew/bin:$PATH"   # docker, și când rulează din launchd

[[ -x "$SERVER_BIN" ]] || { echo "llama-server lipsește: rulează ./install.sh" >&2; exit 1; }
[[ -f "$BIG" || -f "$SMALL" ]] || { echo "Niciun model descărcat: rulează ./download-model.sh" >&2; exit 1; }
mkdir -p "$ROOT/logs"

# 1) Docker (pentru interfață și căutare)
if ! docker info >/dev/null 2>&1; then
  echo "Pornesc Docker Desktop..."
  open -a Docker
  until docker info >/dev/null 2>&1; do sleep 2; done
fi
docker compose up -d open-webui searxng

# 2) Lista de modele pentru router (doar ce există pe disc)
{
  cat <<EOF
# Generat de start-chat.sh. Nu edita: modifică start-chat.sh.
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
EOF
  if [[ -f "$BIG" ]]; then
    echo; echo "[qwen-27b]"; echo "model = $BIG"
    [[ -f "$BIG_MMPROJ" ]] && echo "mmproj = $BIG_MMPROJ"
    # MTP: modelul își ghicește singur următorii tokeni → ~1.5x mai rapid, aceeași calitate
    echo "spec-type = draft-mtp"; echo "spec-draft-n-max = 4"
  fi
  if [[ -f "$SMALL" ]]; then
    echo; echo "[qwen-9b]"; echo "model = $SMALL"
  fi
} > "$PRESETS"

# 3) Serverul de modele (router), dacă nu rulează deja.
# Blocare: dacă scriptul e pornit de două ori deodată (login + Chat Rapid), doar unul pornește serverul.
LOCK="$ROOT/logs/.server-start.lock"
if ! curl -sf "http://127.0.0.1:$PORT/health" >/dev/null; then
  if mkdir "$LOCK" 2>/dev/null; then
    trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT
    echo "Pornesc serverul de modele..."
    nohup "$SERVER_BIN" \
      --models-preset "$PRESETS" --models-max 1 \
      --sleep-idle-seconds $((IDLE_MIN * 60)) \
      --host 127.0.0.1 --port "$PORT" \
      > "$ROOT/logs/llama-server.log" 2>&1 &
    echo $! > "$ROOT/logs/llama-server.pid"
    until curl -sf "http://127.0.0.1:$PORT/health" >/dev/null; do
      kill -0 "$(cat "$ROOT/logs/llama-server.pid")" 2>/dev/null || { echo "Serverul a căzut, vezi logs/llama-server.log" >&2; exit 1; }
      sleep 1
    done
    rmdir "$LOCK" 2>/dev/null || true
  else
    echo "Serverul e deja în curs de pornire; aștept..."
    for _ in $(seq 1 120); do curl -sf "http://127.0.0.1:$PORT/health" >/dev/null && break; sleep 1; done
    if ! curl -sf "http://127.0.0.1:$PORT/health" >/dev/null; then
      rmdir "$LOCK" 2>/dev/null || true   # blocare rămasă de la o pornire întreruptă
      echo "Serverul nu a pornit; rulează din nou ./start-chat.sh" >&2; exit 1
    fi
  fi
fi

# 4) Pre-încarcă modelul implicit, ca primul mesaj să fie rapid
FIRST=qwen-27b
[[ "${MODEL:-}" == "9b" || ! -f "$BIG" ]] && FIRST=qwen-9b
if [[ "$FIRST" == qwen-27b && -z "${NO_PRELOAD:-}" ]]; then
  FREE_GB=$(( $(vm_stat | awk '/Pages (free|inactive|purgeable)/ {gsub("\\.","",$NF); s+=$NF} END {print s}') * 16384 / 1073741824 ))
  if (( FREE_GB < 12 )); then
    echo "Atenție: doar ~${FREE_GB} GB memorie disponibilă; modelul 27B are nevoie de ~16 GB."
    echo "  Închide aplicații grele sau alege „Asistent rapid (9B)” în interfață."
  fi
fi
# (la pornirea automată NO_PRELOAD=1: nu ocupă memorie până la primul mesaj)
if [[ -z "${NO_PRELOAD:-}" ]]; then
  curl -s -X POST "http://127.0.0.1:$PORT/models/load" -H 'Content-Type: application/json' \
    -d "{\"model\":\"$FIRST\"}" >/dev/null 2>&1 || true
fi

# 5) Așteaptă interfața, aplică personajele și deschide browserul
echo "Aștept interfața..."
for _ in $(seq 1 180); do curl -sf http://127.0.0.1:3000/health >/dev/null && break; sleep 2; done
curl -sf http://127.0.0.1:3000/health >/dev/null || { echo "Interfața nu a pornit în 6 minute: docker logs open-webui" >&2; exit 1; }
python3 "$ROOT/src/setup_webui.py" >/dev/null || echo "Avertisment: nu am putut configura personajele."
# Dictare: modelul Whisper se descarcă o singură dată (~0.5 GB) în volumul interfeței
if ! docker exec open-webui test -d /app/backend/data/cache/whisper/models/models--Systran--faster-whisper-small/snapshots; then
  echo "Descarc o singură dată modelul de dictare (Whisper small, ~0.5 GB)..."
  docker exec -e HF_HUB_OFFLINE=0 open-webui python3 -c "from faster_whisper import WhisperModel; WhisperModel('small', device='cpu', compute_type='int8', download_root='/app/backend/data/cache/whisper/models')" >/dev/null 2>&1 \
    || echo "Avertisment: nu am putut descărca modelul de dictare (încerc la următoarea pornire)."
fi
if (( OPEN_BROWSER )); then open http://localhost:3000; fi
echo "Gata: http://localhost:3000   (oprire: ./stop-chat.sh, stare: ./status.sh)"
