#!/usr/bin/env bash
# Arată ce rulează: modelul încărcat, memoria folosită, interfața și căutarea.
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
export PATH="$HOME/.docker/bin:$HOME/Applications/Docker.app/Contents/Resources/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"

echo "== Modele (http://127.0.0.1:8080)"
if curl -sf http://127.0.0.1:8080/health >/dev/null; then
  curl -s http://127.0.0.1:8080/v1/models | python3 -c '
import json, sys
nume = {"loaded": "încărcat (în memorie)", "sleeping": "adormit (memorie eliberată)",
        "unloaded": "neîncărcat", "loading": "se încarcă..."}
for m in json.load(sys.stdin)["data"]:
    s = m.get("status", {}).get("value", "?")
    print("  %-10s %s" % (m["id"], nume.get(s, s)))'
else
  echo "  oprit (pornește cu ./start-chat.sh)"
fi

echo "== Memorie"
vm_stat | awk -v ps=16384 '
  /Pages wired down/ {w=$NF} /Pages free/ {f=$NF} /Pages inactive/ {i=$NF} /Pages purgeable/ {p=$NF}
  END {gsub("\\.","",w); gsub("\\.","",f); gsub("\\.","",i); gsub("\\.","",p);
       printf "  rezervată (GPU/model): %.1f GB   disponibilă: %.1f GB\n", w*ps/2^30, (f+i+p)*ps/2^30}'

echo "== Servicii"
for c in open-webui local-deep-research-searxng; do
  printf "  %-30s %s\n" "$c" "$(docker inspect -f '{{.State.Status}}' "$c" 2>/dev/null || echo 'lipsește')"
done
[[ -d "$HOME/Applications/Chat Local Autostart.app" ]] && echo "  pornire automată la login: activă" || echo "  pornire automată la login: inactivă (./install-autostart.sh)"
echo "  llama.cpp: $(ls -d runtime/llama-b* 2>/dev/null | sort -V | tail -1 | xargs basename 2>/dev/null)"
