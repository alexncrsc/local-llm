#!/usr/bin/env python3
"""Măsoară cât durează: încărcarea fiecărui model, schimbarea între modele, primul cuvânt și viteza de scriere.

    python3 tools/bench.py              (routerul trebuie să ruleze: ./start-chat.sh --no-open)
    python3 tools/bench.py --runs 2

Descarcă modelele între măsurători. La final readuce starea de dinainte (modelul care era încărcat).
Nu trimite nimic personal: doar întrebări fixe, de test.
"""
import argparse, json, time, urllib.request

API = "http://127.0.0.1:8080"
SHORT = "Explică în 3 propoziții de ce cerul e albastru."
LONG = ("Rezumă în 2 propoziții textul de mai jos.\n\n" +
        " ".join(f"Paragraful {i}: echipa a discutat bugetul, termenele și riscurile proiectului, apoi a stabilit pașii următori."
                 for i in range(1, 260)))


def req(path, body=None, timeout=600):
    data = json.dumps(body).encode() if body is not None else None
    r = urllib.request.Request(API + path, data=data, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(r, timeout=timeout) as f:
        return json.loads(f.read() or b"{}")


def states():
    return {m["id"]: m.get("status", {}).get("value") for m in req("/v1/models")["data"]}


def wait(pred, timeout=300):
    t = time.time()
    while time.time() - t < timeout:
        if pred(states()):
            return time.time() - t
        time.sleep(0.1)
    raise TimeoutError


def unload_all():
    for m, s in states().items():
        if s in ("loaded", "loading", "sleeping"):
            req("/models/unload", {"model": m})
    wait(lambda st: all(v not in ("loaded", "loading") for v in st.values()))
    time.sleep(1)


def chat(model, prompt, max_tokens=160):
    """Cerere în flux: timpul până la primul token (include încărcarea, dacă modelul nu era în memorie) + viteza."""
    t0 = time.time()
    body = {"model": model, "stream": True, "max_tokens": max_tokens, "temperature": 0,
            "messages": [{"role": "user", "content": prompt}], "timings_per_token": False}
    r = urllib.request.Request(API + "/v1/chat/completions", data=json.dumps(body).encode(),
                               headers={"Content-Type": "application/json"})
    first, timings = None, {}
    with urllib.request.urlopen(r, timeout=900) as f:
        for line in f:
            line = line.decode().strip()
            if not line.startswith("data:") or line == "data: [DONE]":
                continue
            ev = json.loads(line[5:])
            if ev.get("timings"):
                timings = ev["timings"]
            for c in ev.get("choices", []):
                if first is None and (c.get("delta") or {}).get("content"):
                    first = time.time() - t0
    return {"ttft": first, "total": time.time() - t0, "prompt_tok": timings.get("prompt_n"),
            "prompt_tps": timings.get("prompt_per_second"), "gen_tok": timings.get("predicted_n"),
            "gen_tps": timings.get("predicted_per_second")}


def explicit_load(model):
    t = time.time()
    req("/models/load", {"model": model})
    wait(lambda st: st.get(model) == "loaded")
    return time.time() - t


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=2)
    a = ap.parse_args()
    before = [m for m, s in states().items() if s == "loaded"]
    models = ["qwen-9b", "qwen-27b"]
    rows = []
    try:
        for run in range(a.runs):
            for m in models:
                unload_all()
                rows.append((run, m, "încărcare (nimic în memorie)", explicit_load(m), None))
                rows.append((run, m, "întrebare scurtă, model încărcat", None, chat(m, SHORT)))
                rows.append((run, m, "text lung (~7k tokeni), model încărcat", None, chat(m, LONG, 120)))
            # schimbări: modelul celălalt e încărcat, întrebarea cere alt model (cum face Auto în Chat Rapid)
            unload_all(); explicit_load("qwen-9b")
            rows.append((run, "9b→27b", "schimbare + primul cuvânt", None, chat("qwen-27b", SHORT)))
            rows.append((run, "27b→9b", "schimbare + primul cuvânt", None, chat("qwen-9b", SHORT)))
            unload_all()
            rows.append((run, "qwen-9b", "rece: încărcare + primul cuvânt", None, chat("qwen-9b", SHORT)))
            unload_all()
            rows.append((run, "qwen-27b", "rece: încărcare + primul cuvânt", None, chat("qwen-27b", SHORT)))
    finally:
        unload_all()
        for m in before:
            req("/models/load", {"model": m})
    print(f"{'rulare':6} {'model':9} {'ce':40} {'încărcare':>9} {'1º cuvânt':>9} {'total':>7} {'prompt t/s':>10} {'scris t/s':>9}")
    for run, m, what, load, c in rows:
        f = lambda v, d=1: "-" if v is None else f"{v:.{d}f}"
        c = c or {}
        print(f"{run+1:<6} {m:9} {what:40} {f(load):>9} {f(c.get('ttft')):>9} {f(c.get('total')):>7} "
              f"{f(c.get('prompt_tps'),0):>10} {f(c.get('gen_tps')):>9}")


if __name__ == "__main__":
    main()
