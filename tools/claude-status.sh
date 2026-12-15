#!/bin/bash
# Stare scurtă a proiectului pentru Claude Code (hook SessionStart): ce s-a făcut, ce e nesalvat, ce rulează.
# --save: adaugă instantaneul în .claude/progress.md (hook PreCompact), ca să nu se piardă la compactare.
# Fără date private: doar git, procese de test și starea modelelor locale.
cd "$(dirname "$0")/.." || exit 0
snap() {
  echo "branch: $(git branch --show-current) · $(git rev-list --count @{u}..HEAD 2>/dev/null || echo ?) commit(s) not pushed"
  echo "recent commits:"; git log --oneline -6 --format='  %h %<(90,trunc)%s'
  local st; st=$(git status --short | head -15)
  [ -n "$st" ] && { echo "uncommitted:"; echo "$st" | sed 's/^/  /'; }
  local t; t=$(ps -axo etime=,command= | grep -E '^ *[^ ]+ (bash )?\.?\/?tests/run\.sh' | sed -E 's|^ *([^ ]+) .*run\.sh *|\1 elapsed · run.sh |' | head -3)
  [ -n "$t" ] && { echo "tests running now:"; echo "$t" | sed 's/^/  /'; }
  local m; m=$(curl -s -m 1 http://127.0.0.1:8080/v1/models | python3 -c 'import sys,json
try: print(" · ".join(x["id"] + "=" + x["status"]["value"] for x in json.load(sys.stdin)["data"]))
except Exception: pass' 2>/dev/null)
  echo "models: ${m:-router down}"
}
if [ "$1" = "--save" ]; then
  f=.claude/progress.md
  { echo; echo "## $(date '+%Y-%m-%d %H:%M') snapshot"; snap; } >> "$f"
  # păstrează doar ultimele ~40 de instantanee
  awk '/^## /{n++} {a[NR]=$0; s[NR]=n} END{for(i=1;i<=NR;i++) if (n - s[i] < 40) print a[i]}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
else
  echo "[project status — tools/claude-status.sh]"; snap
  [ -f .claude/progress.md ] && echo "older snapshots: .claude/progress.md (read only if needed)"
fi
exit 0
