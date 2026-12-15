#!/usr/bin/env bash
# Pornește serverul de modele + căutarea web (SearXNG). Chat Rapid (⌥Space) le folosește pe acestea.
# Open WebUI (chatul vechi din browser, http://localhost:3000) pornește doar la cerere, cu --webui.
#
#   ./start-chat.sh                  pornește serverul de modele și căutarea
#   ./start-chat.sh --webui          plus Open WebUI, apoi deschide browserul
#   MODEL=9b ./start-chat.sh         pre-încarcă modelul mic (altfel se pre-încarcă 27B)
#   CTX_SIZE=65536 ./start-chat.sh   context mai lung (mai multă memorie)
#   IDLE_MIN=30 ./start-chat.sh      după câte minute fără mesaje se eliberează memoria (implicit 15)
#   ./start-chat.sh --webui --no-open  Open WebUI fără să deschidă browserul
#
# Un singur model stă în memorie la un moment dat. Când alegi alt model în interfață,
# primul e descărcat automat. După IDLE_MIN minute fără mesaje, modelul eliberează memoria
# și se reîncarcă singur la următorul mesaj (~1–5 s 9B, ~5–10 s 27B; măsurat cu tools/bench.py).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

OPEN_BROWSER=1 WEBUI=0
for a in "$@"; do
  case "$a" in --no-open) OPEN_BROWSER=0 ;; --webui) WEBUI=1 ;; esac
done

BIG="$ROOT/models/Qwen3.8-27B-abliterated-i1-IQ3_M.gguf"
BIG_MMPROJ="$ROOT/models/Qwen3.8-27B-abliterated-mmproj-Q8_0.gguf"
SMALL="$ROOT/models/Qwen3.5-9B-abliterated-Q6_K.gguf"
CTX_SIZE="${CTX_SIZE:-32768}"
IDLE_MIN="${IDLE_MIN:-15}"
PORT=8080
PRESETS="$ROOT/logs/models.ini"
SERVER_BIN="$(ls -d "$ROOT"/runtime/llama-b*/llama-server 2>/dev/null | sort -V | tail -1)"
# docker: Docker Desktop îl pune în ~/.docker/bin (sau în Docker.app), nu mereu în /usr/local/bin; launchd nu citește profilul
export PATH="$HOME/.docker/bin:$HOME/Applications/Docker.app/Contents/Resources/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"

[[ -x "$SERVER_BIN" ]] || { echo "llama-server lipsește: rulează ./install.sh" >&2; exit 1; }
[[ -f "$BIG" || -f "$SMALL" ]] || { echo "Niciun model descărcat: rulează ./download-model.sh" >&2; exit 1; }
mkdir -p "$ROOT/logs"

# 1) Lista de modele pentru router (doar ce există pe disc)
CTX_SIZE="$CTX_SIZE" "$ROOT/models-ini.sh" > "$PRESETS"

# 2) Serverul de modele (router), dacă nu rulează deja.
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

# 3) Pre-încarcă modelul implicit, ca primul mesaj să fie rapid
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

# 5) Docker (căutarea web și, la cerere, Open WebUI). Serverul de modele pornește înainte, deci Chat Rapid merge și fără Docker.
if ! command -v docker >/dev/null 2>&1; then
  echo "Docker nu e instalat (sau nu-l găsesc); Open WebUI și căutarea web nu pornesc." >&2; exit 1
fi
if ! docker info >/dev/null 2>&1; then
  echo "Pornesc Docker Desktop..."
  open -a Docker || true
  for _ in $(seq 1 90); do docker info >/dev/null 2>&1 && break; sleep 2; done
  docker info >/dev/null 2>&1 || { echo "Docker nu a pornit în 3 minute; Open WebUI și căutarea web nu sunt disponibile." >&2; exit 1; }
fi
docker compose up -d searxng
if (( ! WEBUI )); then echo "Gata. Chat: ⌥Space (Chat Rapid). Open WebUI în browser: ./start-chat.sh --webui"; exit 0; fi
docker compose up -d open-webui

# 6) Așteaptă Open WebUI, aplică personajele și deschide browserul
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
