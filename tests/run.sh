#!/usr/bin/env bash
# Testele Chat Rapid, offscreen: fără sunet, fără taste, fără Calendar/Reminders reale, cu istoric izolat.
#   ./tests/run.sh unit [filtru]    fără model (API pe un port gol), ~1–2 min
#   ./tests/run.sh live [filtru]    cu routerul de modele pornit (:8080); schimbă modelul încărcat
#   ./tests/run.sh ux [filtru]      interfața: stări, capturi (tests/.build/ux-shots), layout, fluxuri; model fals (fakellm.py)
#   ./tests/run.sh lite [filtru]    varianta Lite (doar Gemini), cu Google fals
# filtru = regex pe numele cazurilor, ex. ./tests/run.sh unit calendar
set -euo pipefail
cd "$(dirname "$0")"; R="$(cd .. && pwd)"; B="$PWD/.build"
MODE="${1:-unit}"; FILTER="${2:-}"
case "$MODE" in
  unit) PORT=8091; FILES="unit.js"; export HARNESS_OFFLINE=1 ;;
  ux) PORT=8092; FILES="ux.js"; export HARNESS_OFFLINE=1 ;;
  lite) PORT=8093; FILES="ux.js lite.js"; export HARNESS_OFFLINE=1 CHATRAPID_LITE=1 ;;
  live) PORT=8080; FILES="live.js"; curl -sf http://127.0.0.1:8080/health >/dev/null || { echo "Routerul nu rulează: ./start-chat.sh" >&2; exit 1; } ;;
  *) echo "folosire: $0 unit|live|ux|lite [filtru]" >&2; exit 2 ;;
esac
PORT=$PORT ./build.sh >/dev/null
# fișiere de test generate local (Word, RTF, PDF, un binar), ajung în pagină ca base64 (fixtures.js)
FX="$B/fx"; mkdir -p "$FX"
printf 'Raport intern Delta\nBugetul de marketing pentru 2027 este de 48.500 de euro.\nResponsabil: Andreea Pop.\n' > "$FX/doc.txt"
textutil -convert docx -output "$FX/doc.docx" "$FX/doc.txt"; textutil -convert rtf -output "$FX/doc.rtf" "$FX/doc.txt"
cupsfilter "$FX/doc.txt" > "$FX/doc.pdf" 2>/dev/null
head -c 3000 /dev/urandom > "$FX/blob.bin"; printf 'PK\x03\x04' | cat - "$FX/blob.bin" > "$FX/blob.zip"
python3 -I - "$FX" > "$B/fixtures.js" <<'PY'
import base64, json, os, sys
d = sys.argv[1]
print("const FX = " + json.dumps({f.replace(".", "_"): base64.b64encode(open(os.path.join(d, f), "rb").read()).decode() for f in os.listdir(d)}) + ";")
print("const fxFile = (k, name, type = '') => new File([Uint8Array.from(atob(FX[k]), c => c.charCodeAt(0))], name, { type });")
PY
SUP="$(mktemp -d "${TMPDIR:-/tmp}/chatrapid-test.XXXXXX")"; export CAPTURE="$SUP/capture"; mkdir -p "$CAPTURE"
# serverul de embeddings pornit de harness (căutarea după sens) se oprește la final; cel al aplicației tale rămâne
EMB_BEFORE="$(pgrep -f 'embeddinggemma-2-Q8_0.gguf --embedding' | tr '\n' ' ' || true)"
cleanup() {
  pkill -f "$B/harness" 2>/dev/null || true
  for p in $(pgrep -f 'embeddinggemma-2-Q8_0.gguf --embedding' || true); do [[ " $EMB_BEFORE " == *" $p "* ]] || kill "$p" 2>/dev/null || true; done
  rm -rf "$SUP"
}
trap cleanup EXIT
SHOTS="$B/shots"
if [[ "$MODE" == ux || "$MODE" == lite ]]; then
  SHOTS="$B/$MODE-shots"; rm -rf "$SHOTS"; mkdir -p "$SHOTS"
  python3 -I fakellm.py $PORT & FAKE=$!
  trap 'kill $FAKE 2>/dev/null || true; wait $FAKE 2>/dev/null || true; cleanup' EXIT
  for _ in $(seq 1 50); do curl -sf http://127.0.0.1:$PORT/health >/dev/null && break; sleep 0.1; done
fi
python3 -I - "$B/steps.json" "$FILTER" lib.js "$B/fixtures.js" $FILES <<'PY'
import json, sys
out, flt, *files = sys.argv[1:]
code = "\n".join(open(f, encoding="utf-8").read() for f in files)
steps = [{"wait": 1.5},
         {"js": "localStorage.clear(); location.reload(); 'reset'", "wait": 2.5},
         {"js": code + "\n;ttRun(" + json.dumps(flt) + "); 'started'", "wait": 0.5},
         {"until": "window.__T && window.__T.done", "timeout": 7200},
         {"js": "JSON.stringify({ux: window.__UX || {}})", "print": True},
         {"js": "JSON.stringify(window.__T.results)", "print": True}]
json.dump(steps, open(out, "w"), ensure_ascii=False)
PY
# caffeinate -i -s: Mac-ul nu adoarme cât rulează (în sleep, ceasul sare și testele live expiră); doar pe durata rulării
CHATRAPID_SUPPORT="$SUP" LLMROOT="$R" caffeinate -i -s "$B/harness" "$B/steps.json" "$SHOTS" > "$B/out-$MODE.log" 2>&1 || true
python3 -I report.py "$B/out-$MODE.log" "$B/report-$MODE.txt"
