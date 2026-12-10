# Tabelul PASS/FAIL din ieșirea harness-ului (ultima linie „[n] → [...]”).
import json, sys
log, out = sys.argv[1], sys.argv[2]
res = None
for line in open(log, encoding="utf-8", errors="replace"):
    if "→ [" in line:
        try: res = json.loads(line.split("→ ", 1)[1].strip())
        except Exception: pass
if res is None:
    print("Nu am rezultate. Ultimele linii din", log); print("".join(open(log).readlines()[-15:])); sys.exit(1)
lines, bad = [], 0
for r in res:
    bad += not r["ok"]
    lines.append(f'{"PASS" if r["ok"] else "FAIL"}  {r["name"]}  ({r["ms"]} ms){"  — " + r["info"] if r["info"] else ""}')
lines.append(f"\n{len(res) - bad}/{len(res)} trecute, {bad} picate")
open(out, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print("\n".join(l for l in lines if not l.startswith("PASS")) or "toate trecute")
print(f"{len(res) - bad}/{len(res)} trecute · detalii: {out}")
sys.exit(1 if bad else 0)
