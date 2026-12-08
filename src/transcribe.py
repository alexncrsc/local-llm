"""Server local de dictare pentru Chat Rapid (Whisper pe GPU-ul Mac-ului, prin mlx-whisper).

Pornit la nevoie de aplicație: POST /transcribe cu un fișier WAV -> {"text", "language"}.
Se oprește singur după --idle secunde fără folosire, ca să elibereze memoria.
"""
import argparse
import json
import os
import struct
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import numpy as np

MODEL = os.environ.get("WHISPER_MODEL", "mlx-community/whisper-large-v3-turbo")


def cached(repo: str) -> bool:
    try:
        from huggingface_hub import snapshot_download
        snapshot_download(repo, local_files_only=True)
        return True
    except Exception:
        return False


if cached(MODEL):
    os.environ["HF_HUB_OFFLINE"] = "1"   # modelul e descărcat: fără verificări pe internet

import mlx_whisper  # noqa: E402  (după HF_HUB_OFFLINE)

lock = threading.Lock()
last_used = time.time()


def read_wav(data: bytes) -> np.ndarray:
    """WAV PCM 16-bit (și varianta „extensible” scrisă de macOS) -> float32 mono 16 kHz."""
    if data[:4] != b"RIFF" or data[8:12] != b"WAVE":
        raise ValueError("nu e WAV")
    pos, fmt, pcm = 12, None, None
    while pos + 8 <= len(data):
        cid, size = data[pos:pos + 4], struct.unpack("<I", data[pos + 4:pos + 8])[0]
        body = data[pos + 8:pos + 8 + size]
        if cid == b"fmt ":
            fmt = struct.unpack("<HHIIHH", body[:16])
        elif cid == b"data":
            pcm = body
        pos += 8 + size + (size & 1)
    if not fmt or pcm is None:
        raise ValueError("WAV incomplet")
    _, channels, rate, _, _, bits = fmt
    if bits != 16:
        raise ValueError(f"WAV pe {bits} biți nesuportat")
    audio = np.frombuffer(pcm[: len(pcm) // 2 * 2], dtype="<i2").astype(np.float32) / 32768.0
    if channels > 1:
        audio = audio[: len(audio) // channels * channels].reshape(-1, channels).mean(axis=1)
    if rate != 16000 and len(audio):
        n = int(len(audio) * 16000 / rate)
        audio = np.interp(np.linspace(0, len(audio) - 1, n), np.arange(len(audio)), audio).astype(np.float32)
    return audio


def transcribe(audio: np.ndarray, language=None) -> dict:
    with lock:
        r = mlx_whisper.transcribe(audio, path_or_hf_repo=MODEL, language=language,
                                   condition_on_previous_text=False, verbose=None)
    return {"text": r.get("text", "").strip(), "language": r.get("language", "")}


class Handler(BaseHTTPRequestHandler):
    def reply(self, code: int, obj: dict) -> None:
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.reply(200, {"ok": True, "model": MODEL})
        else:
            self.reply(404, {"error": "not found"})

    def do_POST(self):
        global last_used
        if not self.path.startswith("/transcribe"):
            return self.reply(404, {"error": "not found"})
        last_used = time.time()
        try:
            n = int(self.headers.get("Content-Length", 0))
            if n <= 0 or n > 200_000_000:
                return self.reply(400, {"error": "fișier audio lipsă sau prea mare"})
            lang = None
            if "lang=" in self.path:
                lang = self.path.split("lang=", 1)[1].split("&")[0] or None
            out = transcribe(read_wav(self.rfile.read(n)), lang)
            self.reply(200, out)
        except Exception as e:  # noqa: BLE001
            self.reply(500, {"error": str(e)})
        finally:
            last_used = time.time()

    def log_message(self, *args):
        pass


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--port", type=int, default=8082)
    ap.add_argument("--idle", type=int, default=300, help="secunde fără folosire până se oprește")
    ap.add_argument("--test", help="transcrie un fișier WAV și iese")
    a = ap.parse_args()

    if a.test:
        with open(a.test, "rb") as f:
            print(json.dumps(transcribe(read_wav(f.read())), ensure_ascii=False))
        return

    t0 = time.time()
    transcribe(np.zeros(8000, dtype=np.float32))   # încarcă modelul înainte să răspundem la /health
    print(f"whisper gata în {time.time() - t0:.1f} s ({MODEL}) pe portul {a.port}", flush=True)

    server = ThreadingHTTPServer(("127.0.0.1", a.port), Handler)

    def watchdog():
        while True:
            time.sleep(10)
            if time.time() - last_used > a.idle and not lock.locked():
                print("inactiv, mă opresc (memorie eliberată)", flush=True)
                os._exit(0)

    threading.Thread(target=watchdog, daemon=True).start()
    server.serve_forever()


if __name__ == "__main__":
    main()
