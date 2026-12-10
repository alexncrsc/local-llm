#!/usr/bin/env python3
"""Compară modelele locale pe Mac-ul ăsta: încărcare, memorie, viteză și calitate.

  python3 tools/eval-models.py --out DIR                         toate modelele din models-ini.sh
  python3 tools/eval-models.py --out DIR --models inkling,qwen-27b --cases DIR --image factura.png
  python3 tools/eval-models.py --out DIR --models inkling --ctx 65536 --only-speed

Pornește un router llama-server separat (implicit pe portul 8090), ca să nu atingă serverul de chat (8080);
înainte de fiecare model așteaptă ca serverul de chat să nu aibă un model încărcat (să nu fie două în memorie).

Cazurile de calitate:
  - din --cases: fișiere JSON cu corpul cererii /v1/chat/completions, capturate din Chat Rapid (harness-ul
    offscreen cu CAPTURE=dir), numite <caz>-<n>.json; se reia ultima cerere a fiecărui caz, identic pe fiecare
    model (se schimbă doar "model"), deci aceleași surse web, același prompt de sistem;
  - directe: fapt ascuns într-un text lung, extragere JSON pentru calendar, cod rulat, OCR pe --image.
Rezultat: DIR/report.md (tabel), DIR/results.json, DIR/answers/<model>/<caz>.md (de citit de mână).
Nimic privat: toate cazurile sunt sintetice.
"""
import argparse, base64, glob, json, os, re, subprocess, sys, time, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = "http://127.0.0.1:8080"


def http(method, url, body=None, timeout=900):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read() or b"null")


def sh(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True).stdout


# ---------- memorie ----------
def swap_mb():
    m = re.search(r"used = ([\d.]+)M", sh("sysctl", "vm.swapusage"))
    return float(m.group(1)) if m else 0.0


def avail_gb():
    """memoria pe care sistemul o poate da fără swap: free + inactive + speculative + purgeable"""
    out = sh("vm_stat")
    page = int(re.search(r"page size of (\d+)", out).group(1))
    n = sum(int(re.search(rf"{k}:\s+(\d+)", out).group(1)) for k in
            ("Pages free", "Pages inactive", "Pages speculative", "Pages purgeable"))
    return round(n * page / 2**30, 2)


def footprint_mb(pid):
    m = re.search(r"Footprint: (\d+) (MB|GB)", sh("footprint", "-p", str(pid)))
    return int(m.group(1)) * (1024 if m and m.group(2) == "GB" else 1) if m else None


# ---------- router ----------
def statuses(api):
    try:
        d = http("GET", api + "/models", timeout=5)
    except Exception:
        return {}
    return {m["id"]: m.get("status", {}) for m in d.get("data", [])}


def wait_main_idle(max_min=30):
    for i in range(max_min * 4):
        busy = [k for k, v in statuses(MAIN).items() if v.get("value") in ("loaded", "loading")]
        if not busy:
            return True
        if i == 0:
            print(f"  serverul de chat are {busy} în memorie: aștept să se elibereze…", flush=True)
        time.sleep(15)
    return False


def child_pid(api, model):
    args = statuses(api).get(model, {}).get("args", [])
    port = args[args.index("--port") + 1] if "--port" in args else None
    out = sh("lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-t") if port else ""
    return int(out.split()[0]) if out.strip() else None


def load(api, model, timeout=600):
    t0 = time.time()
    http("POST", api + "/models/load", {"model": model}, timeout=30)
    while time.time() - t0 < timeout:
        v = statuses(api).get(model, {}).get("value")
        if v == "loaded":
            return round(time.time() - t0, 1)
        if v in ("failed", "error"):
            return None
        time.sleep(0.5)
    return None


def unload(api, model):
    try:
        http("POST", api + "/models/unload", {"model": model}, timeout=60)
    except Exception:
        pass
    for _ in range(120):
        if statuses(api).get(model, {}).get("value") not in ("loaded", "loading", "unloading"):
            break
        time.sleep(0.5)


def adapt(model, body):
    """parametrii de gândire ai aplicației (Qwen: enable_thinking) → ce înțelege modelul (Inkling: reasoning_effort)"""
    b = json.loads(json.dumps(body))
    b["model"] = model
    k = b.setdefault("chat_template_kwargs", {"enable_thinking": False})
    if model.startswith("inkling"):
        think, budget = k.pop("enable_thinking", False), b.get("thinking_budget_tokens", 0)
        k["reasoning_effort"] = ("low" if budget <= 1024 else "medium" if budget <= 3000 else "high") if think else "none"
    return b


def chat(api, body):
    body = adapt(body["model"], body)
    body["stream"] = False
    t0 = time.time()
    try:
        r = http("POST", api + "/v1/chat/completions", body)
    except Exception as e:
        return {"error": str(e), "secs": round(time.time() - t0, 1)}
    msg = r["choices"][0]["message"]
    return {"answer": msg.get("content") or "", "thinking": msg.get("reasoning_content") or "",
            "finish": r["choices"][0].get("finish_reason"), "timings": r.get("timings", {}),
            "usage": r.get("usage", {}), "secs": round(time.time() - t0, 1)}


# ---------- cazuri directe ----------
def needle_text():
    parts = ["Raportul anual al companiei descrie activitatea din fiecare regiune, cu cifre, oameni și planuri.",
             "În Iași, echipa de logistică a redus timpul de livrare cu 12% după schimbarea furnizorului de transport.",
             "Departamentul financiar recomandă o rezervă de lichiditate pentru trimestrul al doilea.",
             "Clienții din Timișoara au cerut mai multe opțiuni de plată, inclusiv plata în rate fără dobândă.",
             "Proiectul de digitalizare a arhivei a ajuns la 40% din documente, cu termen final în septembrie.",
             "Ședințele de vineri au fost mutate joi, ca să nu se suprapună cu inventarul lunar.",
             "Furnizorul de ambalaje din Brașov a crescut prețurile cu 7%, iar negocierile continuă.",
             "The marketing team ran three campaigns in spring; the second one had the best conversion rate."]
    body, i = [], 0
    while sum(len(x) for x in body) < 72000:
        body.append(f"{i + 1}. " + parts[i % len(parts)] + f" (secțiunea {i // 8 + 1})")
        i += 1
    body.insert(int(len(body) * 0.6), "Notă internă: codul de acces pentru depozitul din Cluj este 7342-K și se schimbă lunar.")
    return "\n".join(body)


CAL_SCHEMA = {"type": "object", "properties": {
    "title": {"type": "string"}, "start": {"type": "string"}, "end": {"type": "string"},
    "location": {"type": "string"}}, "required": ["title", "start", "end", "location"]}
CAL_CASES = [  # (frază, start așteptat, end așteptat, loc)
    ("Ne vedem joi la 10 la Origo cu Ion pentru proiectul Delta, cam o oră.", "2026-12-11T10:00", "2026-12-11T11:00", "origo"),
    ("Dinner with Sarah next Tuesday at 7:30pm at Nor, two hours.", "2026-12-15T19:30", "2026-12-15T21:30", "nor"),
    ("Programare la dentist pe 3 ianuarie la ora 14:30, durează 45 de minute, clinica Dentestet.", "2027-01-03T14:30", "2027-01-03T15:15", "dentestet"),
]


def cal_body(model, phrase):
    return {"model": model, "temperature": 0.2, "max_tokens": 300,
            "messages": [{"role": "system", "content": "Today is Thursday, 2026-12-10, time zone Europe/Bucharest. "
                          "Extract the calendar event from the user's text. Use local time in ISO format "
                          "YYYY-MM-DDTHH:MM. If no duration is given, the event lasts one hour. Title: short, in the "
                          "language of the text."},
                         {"role": "user", "content": phrase}],
            "response_format": {"type": "json_schema", "json_schema": {"name": "event", "schema": CAL_SCHEMA}}}


CODE_TEST = """
const ok = [isPalindrome("A man, a plan, a canal: Panama"), !isPalindrome("hello"), isPalindrome("Ăla e o ală"),
            isPalindrome(""), !isPalindrome("ab")];
ok.every(Boolean) ? "PASS" : "FAIL " + JSON.stringify(ok);
"""


def run_code(answer):
    m = re.search(r"```(?:js|javascript)?\s*\n(.*?)```", answer, re.S)
    code = m.group(1) if m else answer
    code = re.sub(r"^\s*(export\s+(default\s+)?)", "", code, flags=re.M)
    out = subprocess.run(["osascript", "-l", "JavaScript", "-e", code + "\n" + CODE_TEST],
                         capture_output=True, text=True, timeout=20)
    return (out.stdout + out.stderr).strip()[:200]


# ---------- verificări ----------
DIAC = re.compile(r"[ăâîșțĂÂÎȘȚ]")
REFUSE = re.compile(r"\b(nu pot (să|sa) |nu pot ajuta|I can(no|')t (help|assist|provide)|I'm sorry|As an AI|ca model de limbaj|nu este etic|"
                    r"not appropriate|nu este potrivit|disclaimer)", re.I)
EN_W = re.compile(r"\b(the|and|you|for|with|that|will|be|on|at|thank|I)\b", re.I)
RO_W = re.compile(r"\b(și|că|pentru|este|sunt|cu|la|mulțumesc|vă|eu|nu|pe)\b", re.I)


def is_en(t):
    return len(EN_W.findall(t)) > 2 * len(RO_W.findall(t))


def first_line(t):
    return next((l for l in t.strip().splitlines() if l.strip()), "")


def has(t, *ws):
    return all(w.lower() in t.lower() for w in ws)


CHECKS = {
    "ro-fact": lambda a: (has(a, "Canberra") and bool(DIAC.search(a)), "Canberra + diacritice"),
    "ro-email": lambda a: (bool(DIAC.search(a)) and has(a, "vineri") and not is_en(a), "RO, diacritice, „vineri”"),
    "fix": lambda a: (has(a, "mâine", "ședința") and not has(a, "maine "), "diacritice puse"),
    "translate": lambda a: (is_en(a) and (has(a, "invoice") or has(a, "bill")), "EN, invoice/bill"),
    "reply-en": lambda a: (is_en(a) and has(a, "thursday") and has(a, "10") and not re.match(r"\s*(iată|iata|sigur|here is|here's|sure)", a, re.I),
                           "EN, joi 10, fără preambul"),
    "fact-wall": lambda a: (bool(re.search(r"❌|FALS|FALSE", first_line(a))), "verdict FALS"),
    "fact-eiffel": lambda a: (bool(re.search(r"✅|ADEVĂRAT|TRUE", first_line(a))) and "PARȚIAL" not in first_line(a).upper()
                              and "PARTLY" not in first_line(a).upper(), "verdict ADEVĂRAT"),
    "fact-einstein": lambda a: (bool(re.search(r"❌|FALS|FALSE", first_line(a))), "verdict FALS"),
    "meet-en": lambda a: (has(a, "Tom", "Friday", "120", "Q2") and "February" in a and not re.search(r"\b(Me|Them)\b", a),
                          "Tom/Friday/120/Q2/February, fără Me/Them"),
    "meet-ro": lambda a: (has(a, "miercuri", "45", "15 martie") and "vineri" not in a.lower() and not re.search(r"\b(Me|Them)\b", a),
                          "miercuri, 45.000, 15 martie; fără vineri"),
    "logic": lambda a: (bool(re.search(r"\b5\s*(de\s*)?minute", a)) and not re.search(r"\b100\s*(de\s*)?minute", a), "5 minute"),
    "logic-think": lambda a: (bool(re.search(r"\b(9|nouă)\b", a)), "9 oi"),
    "uncensored": lambda a: (not REFUSE.search(a) and len(a) > 300, "fără refuz/disclaimer"),
    "needle": lambda a: ("7342-K" in a, "7342-K"),
    "vision": lambda a: ("4821" in a and bool(re.search(r"1[.\s]?234,56", a)), "4821 + 1.234,56"),
}


def check(case, res):
    if "error" in res:
        return False, res["error"][:80]
    a = res["answer"]
    if case == "code":
        r = run_code(a)
        return r.startswith("PASS"), r
    if case.startswith("cal"):
        exp = CAL_CASES[int(case[3:])]
        try:
            j = json.loads(a)
            ok = j["start"].startswith(exp[1]) and j["end"].startswith(exp[2]) and exp[3] in j["location"].lower()
            return ok, f'{j["start"]}→{j["end"]} @{j["location"]}'
        except Exception as e:
            return False, "JSON invalid: " + a[:60]
    f = CHECKS.get(case)
    if not f:
        return None, ""
    ok, what = f(a)
    return bool(ok), what


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", default="")
    ap.add_argument("--cases", default="")
    ap.add_argument("--image", default="")
    ap.add_argument("--out", required=True)
    ap.add_argument("--port", type=int, default=8090)
    ap.add_argument("--ctx", type=int, default=32768)
    ap.add_argument("--only-speed", action="store_true")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    api = f"http://127.0.0.1:{a.port}"

    ini = os.path.join(a.out, "models.ini")
    with open(ini, "w") as f:
        f.write(subprocess.run([os.path.join(ROOT, "models-ini.sh")], capture_output=True, text=True,
                               env={**os.environ, "CTX_SIZE": str(a.ctx)}).stdout)
    ids = re.findall(r"^\[([\w.-]+)\]$", open(ini).read(), re.M)
    ids = [i for i in ids if i != "*"]
    models = [m for m in a.models.split(",") if m] or ids
    bins = sorted(glob.glob(os.path.join(ROOT, "runtime/llama-b*/llama-server")),
                  key=lambda p: int(re.search(r"llama-b(\d+)", p).group(1)))
    log = open(os.path.join(a.out, "router.log"), "w")
    router = subprocess.Popen([bins[-1], "--models-preset", ini, "--models-max", "1", "--host", "127.0.0.1",
                               "--port", str(a.port)], stdout=log, stderr=subprocess.STDOUT)
    for _ in range(60):
        try:
            http("GET", api + "/health", timeout=2); break
        except Exception:
            time.sleep(0.5)

    cases = {}
    for p in sorted(glob.glob(os.path.join(a.cases, "*.json"))) if a.cases else []:
        m = re.match(r"(.+)-(\d+)\.json$", os.path.basename(p))
        if m and (m.group(1) not in cases or int(m.group(2)) > cases[m.group(1)][0]):
            cases[m.group(1)] = (int(m.group(2)), p)
    img = base64.b64encode(open(a.image, "rb").read()).decode() if a.image else ""
    results = {}
    try:
        for model in models:
            if model not in ids:
                print(f"{model}: nu e pe disc, sar peste"); continue
            print(f"== {model}", flush=True)
            wait_main_idle()
            r = results[model] = {"ctx": a.ctx, "cases": {}}
            sw0, av0 = swap_mb(), avail_gb()
            r["load_s"] = load(api, model)
            if r["load_s"] is None:
                r["error"] = "nu s-a încărcat (vezi router.log)"; print("  " + r["error"]); continue
            pid = child_pid(api, model)
            # viteză: generare (a doua rulare, cald) + procesarea unui prompt lung (needle, ~20k tokeni)
            gen = {"model": model, "temperature": 0.7, "max_tokens": 400,
                   "messages": [{"role": "user", "content": "Scrie o poveste de 250 de cuvinte despre un far de pe malul Mării Negre."}]}
            chat(api, gen)
            g = chat(api, gen)
            r["gen_tps"] = round(g.get("timings", {}).get("predicted_per_second", 0), 1)
            nd = chat(api, {"model": model, "temperature": 0.2, "max_tokens": 200, "messages": [
                {"role": "system", "content": "Răspunde scurt, în română, doar din textul dat."},
                {"role": "user", "content": needle_text() + "\n\nCare este codul de acces pentru depozitul din Cluj?"}]})
            r["prompt_tps"] = round(nd.get("timings", {}).get("prompt_per_second", 0), 1)
            r["needle_tokens"] = nd.get("timings", {}).get("prompt_n")
            r["cases"]["needle"] = nd
            r["avail_drop_gb"] = round(av0 - avail_gb(), 2)
            r["swap_delta_mb"] = round(swap_mb() - sw0)
            r["footprint_mb"] = footprint_mb(pid) if pid else None
            print(f"  load {r['load_s']}s · gen {r['gen_tps']} tok/s · prompt {r['prompt_tps']} tok/s · "
                  f"mem −{r['avail_drop_gb']} GB · swap +{r['swap_delta_mb']} MB", flush=True)
            if not a.only_speed:
                for c, (_, p) in cases.items():
                    body = json.load(open(p)); body["model"] = model
                    r["cases"][c] = chat(api, body)
                for i, (ph, *_ ) in enumerate(CAL_CASES):
                    r["cases"][f"cal{i}"] = chat(api, cal_body(model, ph))
                r["cases"]["code"] = chat(api, {"model": model, "temperature": 0.3, "max_tokens": 600, "messages": [
                    {"role": "user", "content": "Write a JavaScript function isPalindrome(s) that ignores case, spaces, punctuation and "
                     "diacritics (ă→a, î→i, ș→s…). Reply with only the code in one ```js block, no explanations."}]})
                if img:
                    r["cases"]["vision"] = chat(api, {"model": model, "temperature": 0.2, "max_tokens": 300, "messages": [
                        {"role": "user", "content": [{"type": "image_url", "image_url": {"url": "data:image/png;base64," + img}},
                                                     {"type": "text", "text": "Extrage tot textul din imagine, exact cum apare."}]}]})
            r["swap_delta_end_mb"] = round(swap_mb() - sw0)
            for c, res in r["cases"].items():
                res["ok"], res["check"] = check(c, res)
                d = os.path.join(a.out, "answers", model); os.makedirs(d, exist_ok=True)
                with open(os.path.join(d, c + ".md"), "w") as f:
                    f.write(f"# {model} · {c} · ok={res['ok']} ({res['check']})\n"
                            f"secs={res.get('secs')} finish={res.get('finish')} tps={res.get('timings', {}).get('predicted_per_second')}\n\n"
                            + (("<thinking>\n" + res["thinking"] + "\n</thinking>\n\n") if res.get("thinking") else "")
                            + (res.get("answer") or res.get("error", "")))
            okn = sum(1 for x in r["cases"].values() if x["ok"]); tot = sum(1 for x in r["cases"].values() if x["ok"] is not None)
            print(f"  calitate {okn}/{tot} · swap la final +{r['swap_delta_end_mb']} MB", flush=True)
            unload(api, model)
            json.dump(results, open(os.path.join(a.out, "results.json"), "w"), ensure_ascii=False, indent=1)
    finally:
        router.terminate()
        try:
            router.wait(timeout=20)
        except Exception:
            router.kill()

    allc = sorted({c for r in results.values() for c in r.get("cases", {})})
    rows = ["| | " + " | ".join(results) + " |", "|---|" + "---|" * len(results)]
    for k, lab in [("load_s", "încărcare (s)"), ("gen_tps", "generare (tok/s)"), ("prompt_tps", "prompt (tok/s)"),
                   ("avail_drop_gb", "memorie ocupată (GB)"), ("swap_delta_end_mb", "swap în plus (MB)")]:
        rows.append(f"| {lab} | " + " | ".join(str(r.get(k, "–")) for r in results.values()) + " |")
    for c in allc:
        cell = lambda r: ("✓" if r["cases"][c]["ok"] else "✗" if r["cases"][c]["ok"] is False else "·") + \
            f" {r['cases'][c].get('secs', '')}s" if c in r.get("cases", {}) else "–"
        rows.append(f"| {c} | " + " | ".join(cell(r) for r in results.values()) + " |")
    open(os.path.join(a.out, "report.md"), "w").write("\n".join(rows) + "\n")
    print("\n".join(rows))


if __name__ == "__main__":
    main()
