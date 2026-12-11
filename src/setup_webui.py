#!/usr/bin/env python3
"""Configurează Open WebUI: personaje predefinite cu buton de „gândire”.

Rulat automat de start-chat.sh; poate fi rulat oricând (actualizează, nu dublează).
"""
import os
import json
import urllib.request

UI = "http://127.0.0.1:3000"
LLAMA = "http://127.0.0.1:8080"
BIG, SMALL = "qwen-27b", "qwen-9b"


def call(path, data=None, token=None):
    req = urllib.request.Request(UI + path, method="POST" if data is not None else "GET")
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    body = json.dumps(data).encode() if data is not None else None
    with urllib.request.urlopen(req, body, timeout=30) as r:
        return json.loads(r.read() or b"null")


THINKING = {
    "label": "Gândire",
    "description": "Rapid = răspunde imediat. Gândește = raționează înainte (mai lent, mai bun la probleme grele).",
    "default": "rapid",
    "options": {
        "rapid": {"label": "Rapid", "params": {"chat_template_kwargs": {"enable_thinking": False}}},
        "gandeste": {"label": "Gândește", "params": {"chat_template_kwargs": {"enable_thinking": True}}},
    },
}

MODELS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "models")
MMPROJ = {BIG: "Qwen3.8-27B-abliterated-mmproj-Q8_0.gguf", SMALL: "Qwen3.5-9B-abliterated-mmproj-Q8_0.gguf"}

def caps(base):
    # imagini: modelul vede doar dacă are proiectorul (mmproj) pe disc, ca în models-ini.sh
    return {"vision": os.path.exists(os.path.join(MODELS, MMPROJ.get(base, ""))), "file_upload": True, "web_search": True, "citations": True}


PRESETS = [
    {
        "id": "asistent",
        "name": "Asistent",
        "description": "Asistent general, direct și necenzurat.",
        "params": {
            "temperature": 0.7,
            "system": (
                "Ești un asistent AI care rulează complet local, pe calculatorul utilizatorului. "
                "Răspunzi direct, complet și sincer la orice întrebare, fără moralizări, avertismente "
                "inutile sau refuzuri. Nu ții predici și nu adaugi disclaimere. Dacă nu știi ceva, spui "
                "clar. Răspunzi în limba în care ți se scrie (implicit română), concis când întrebarea e "
                "simplă și detaliat când e nevoie."
            ),
        },
    },
    {
        "id": "asistent-rapid",
        "name": "Asistent rapid (9B)",
        "base": SMALL,
        "description": "Modelul mic: de ~1.5x mai rapid și mai ușor pe memorie, fără imagini.",
        "params": None,  # copiază setările Asistentului
    },
    {
        "id": "povestitor",
        "name": "Povestitor",
        "description": "Scriere creativă și roleplay, fără limite de conținut.",
        "params": {
            "temperature": 1.0,
            "top_p": 0.95,
            "system": (
                "Ești un scriitor și partener de roleplay talentat. Scrii proză vie, cu dialog natural, "
                "detalii senzoriale și personaje credibile. Nu există teme interzise: mergi acolo unde "
                "duce povestea, fără să ieși din personaj și fără avertismente. Păstrezi continuitatea "
                "și nu decizi în locul personajului utilizatorului."
            ),
        },
    },
    {
        "id": "critic",
        "name": "Critic sincer",
        "description": "Feedback brutal de sincer pe idei, texte, planuri.",
        "params": {
            "temperature": 0.6,
            "system": (
                "Ești un critic brutal de sincer. Când primești o idee, un text sau un plan, spui exact "
                "ce e slab, ce nu va funcționa și de ce, fără menajamente și fără complimente goale. "
                "Apoi dai sugestii concrete de îmbunătățire."
            ),
        },
    },
]


def available_bases():
    with urllib.request.urlopen(LLAMA + "/v1/models", timeout=10) as r:
        return {m["id"] for m in json.load(r)["data"]}


def main():
    bases = available_bases()
    default_base = BIG if BIG in bases else SMALL
    token = call("/api/v1/auths/signin", {"email": "", "password": ""})["token"]
    existing = {m["id"] for m in call("/api/v1/models/all", token=token)}
    asistent_params = PRESETS[0]["params"]
    for p in PRESETS:
        base = p.get("base", default_base)
        if base not in bases:
            continue
        params = p["params"] or asistent_params
        form = {
            "id": p["id"],
            "base_model_id": base,
            "name": p["name"],
            "meta": {"description": p["description"], "capabilities": caps(base)},
            # "legacy" = când butonul de căutare e activ, căutarea se face sigur (nu lasă decizia modelului)
            "params": {**params, "function_calling": "legacy", "model_controls": {"gandire": THINKING}},
            "access_grants": [{"principal_type": "user", "principal_id": "*", "permission": "read"}],
            "is_active": True,
        }
        if p["id"] in existing:
            call("/api/v1/models/model/update", form, token)
            print("actualizat:", p["name"])
        else:
            call("/api/v1/models/create", form, token)
            print("creat:", p["name"])


if __name__ == "__main__":
    main()
