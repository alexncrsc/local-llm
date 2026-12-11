#!/usr/bin/env bash
# Salvează conversațiile, personajele și setările interfeței în backups/.
#   ./backup.sh                          face un backup nou
#   ./backup.sh --restore backups/X.tgz  restaurează (înlocuiește datele actuale!)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
export PATH="$HOME/.docker/bin:$HOME/Applications/Docker.app/Contents/Resources/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"
mkdir -p backups

if [[ "${1:-}" == "--restore" ]]; then
  FILE="${2:?folosire: ./backup.sh --restore backups/fisier.tgz}"
  [[ -f "$FILE" ]] || { echo "Nu există: $FILE" >&2; exit 1; }
  echo "Fac întâi un backup al stării actuale, ca să poți reveni..."
  "$0"
  docker compose stop open-webui >/dev/null
  DIR="$(cd "$(dirname "$FILE")" && pwd)"   # merge și cu cale absolută, și relativă
  docker run --rm --volumes-from open-webui -v "$DIR":/b --entrypoint sh \
    ghcr.io/open-webui/open-webui:main -c "cd /app/backend/data && find . -mindepth 1 -maxdepth 1 ! -name cache -exec rm -rf {} + && tar xzf /b/$(basename "$FILE")"
  docker compose up -d open-webui >/dev/null
  echo "Restaurat din $FILE."
  exit 0
fi

docker inspect open-webui >/dev/null 2>&1 || { echo "Containerul open-webui nu există; pornește întâi ./start-chat.sh" >&2; exit 1; }
docker start open-webui >/dev/null
OUT="backups/open-webui-$(date +%Y-%m-%d_%H%M%S).tgz"
# fără cache (modele Whisper etc. se descarcă din nou)
# baza de date copiată consistent (sqlite backup), chiar dacă interfața rulează
docker exec open-webui sh -c 'python3 -c "import sqlite3; sqlite3.connect(\"/app/backend/data/webui.db\").backup(sqlite3.connect(\"/tmp/webui.db\"))" \
  && tar czf - -C /app/backend/data --exclude=./cache --exclude="./webui.db*" . -C /tmp webui.db; rm -f /tmp/webui.db' > "$OUT"
echo "Backup: $OUT ($(du -h "$OUT" | cut -f1))"
# păstrează ultimele 10
ls -1t backups/open-webui-*.tgz | tail -n +11 | xargs rm -f 2>/dev/null || true
