# Server de model fals pentru testele de interfață (tests/run.sh ux): imită routerul llama.cpp
# (/health, /v1/models, /models/load|unload, /v1/chat/completions cu streaming SSE).
# Testele îl controlează din pagină cu POST /__script: răspunsul, gândirea, viteza, erori, căderi la mijloc.
import json, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8091
DEFAULT = {"answer": "OK.", "think": "", "delay_ms": 0, "chunk": 12, "status": 200, "error": "",
           "cut_after": -1, "broken": False, "aux": "", "hang_ms": 0, "usage": None, "aux_usage": None}
S = {"script": dict(DEFAULT), "models": {"qwen-9b": "loaded", "qwen-27b": "unloaded"}, "requests": 0, "streams": 0}


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a): pass

    def cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")

    def json(self, obj, code=200):
        b = json.dumps(obj).encode()
        self.send_response(code); self.cors()
        self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b)))
        self.end_headers(); self.wfile.write(b)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        try: return json.loads(self.rfile.read(n) or b"{}")
        except Exception: return {}

    def do_OPTIONS(self):
        self.send_response(204); self.cors(); self.send_header("Content-Length", "0"); self.end_headers()

    def do_GET(self):
        if self.path.startswith("/health"): return self.json({"status": "ok"})
        if self.path.startswith("/v1/models"):
            return self.json({"data": [{"id": k, "status": {"value": v, "args": ["--mmproj", "x"]}} for k, v in S["models"].items()]})
        if self.path.startswith("/__state"): return self.json(S)
        self.json({"error": "not found"}, 404)

    def do_POST(self):
        b = self.body()
        if self.path == "/__script":
            S["script"] = {**DEFAULT, **b}; return self.json({"ok": True})
        if self.path == "/__models":
            S["models"].update(b); return self.json({"ok": True})
        if self.path in ("/models/load", "/models/unload"):
            m = b.get("model")
            if not self.path.endswith("unload") and S["models"].get(m) == "sleeping":      # ca routerul adevărat
                return self.json({"error": {"message": "model is already running"}}, 400)
            if self.path.endswith("unload"): S["models"][m] = "unloaded"
            else:
                for k in S["models"]: S["models"][k] = "unloaded" if k != m else "loaded"
            return self.json({"success": True})
        if self.path.startswith("/gemini/"):         # Gemini fals: ținem minte ce a primit „Google”
            S["cloud"] = S.get("cloud", []) + [{"auth": self.headers.get("Authorization"), "body": b}]
            S["requests"] += 1
            # ca la Google: un id care nu e în documentație (verificat 27 dec. 2026) primește 404
            if b.get("model") not in ("gemini-4-neon", "gemini-4-hydrogen", "gemini-3.8-flash", "gemma-4-31b-it"):
                return self.json([{"error": {"code": 404, "message": "model not found", "status": "NOT_FOUND"}}], 404)
            return self.chat(b)
        if self.path == "/__cloudclear":
            S["cloud"] = []; return self.json({"ok": True})
        if self.path.startswith("/v1/chat/completions"):
            S["requests"] += 1
            return self.chat(b)
        self.json({"error": "not found"}, 404)

    def chat(self, b):
        sc = S["script"]
        S["last"] = b.get("messages")          # și apelurile ajutătoare, nu doar răspunsurile
        if sc["hang_ms"]: time.sleep(sc["hang_ms"] / 1000)
        if sc["status"] != 200:
            return self.json({"error": {"message": sc["error"] or "fake error"}}, sc["status"])
        if b.get("stream"):
            S["streams"] += 1
            S["sent"] = (S.get("sent", []) + [b.get("messages", [])])[-4:]     # testele verifică prefixul stabil
        if not b.get("stream"):
            return self.json({"choices": [{"message": {"role": "assistant", "content": sc["aux"]}}], **({"usage": sc["aux_usage"]} if sc["aux_usage"] else {})})
        self.send_response(200); self.cors()
        self.send_header("Content-Type", "text/event-stream"); self.send_header("Connection", "close"); self.end_headers()

        def send(obj):
            self.wfile.write(b"data: " + (obj if isinstance(obj, bytes) else json.dumps(obj).encode()) + b"\n\n"); self.wfile.flush()
        try:
            n = sc["chunk"]
            for i in range(0, len(sc["think"]), n):
                send({"choices": [{"delta": {"reasoning_content": sc["think"][i:i + n]}}]}); time.sleep(sc["delay_ms"] / 1000)
            text, sent = sc["answer"], 0
            for i in range(0, len(text), n):
                if sc["cut_after"] >= 0 and sent >= sc["cut_after"]: return          # serverul cade la mijloc
                if sc["broken"] and i == n: send(b"{not json")
                send({"choices": [{"delta": {"content": text[i:i + n]}}]}); sent += n
                time.sleep(sc["delay_ms"] / 1000)
            send({"choices": [{"delta": {}, "finish_reason": "stop"}], "timings": {"predicted_per_second": 42.0, "prompt_per_second": 400.0}})
            if sc["usage"] and (b.get("stream_options") or {}).get("include_usage"): send({"choices": [], "usage": sc["usage"]})
            send(b"[DONE]")
        except (BrokenPipeError, ConnectionResetError):
            pass                                                                   # Stop din aplicație


ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
