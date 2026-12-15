# Chat local necenzurat

Două modele necenzurate („abliterated”) rulate de llama.cpp pe GPU-ul Apple Silicon, cu interfața
**Open WebUI** în browser. Totul rulează local (porturi legate doar de 127.0.0.1), fără cont și fără telemetrie.

| Model | Viteză (M4 Pro) | Memorie | Imagini | Pentru |
|---|---|---|---|---|
| **Qwen3.8-27B** i1-IQ3_M + MTP | ~17–29 tok/s | ~16 GB | da | calitate maximă (implicit) |
| **Qwen3.5-9B** Q6_K | ~33 tok/s | ~9 GB | da | răspunsuri rapide, memorie puțină |

Pași concreți de pornire: [INSTRUCTIONS how to start.md](INSTRUCTIONS%20how%20to%20start.md). Lista funcțiilor: [FEATURES.txt](FEATURES.txt).

## Instalare (o singură dată)
```bash
./install.sh              # llama.cpp (Metal) + SearXNG
./download-model.sh       # 27B (~12.8 GB) + modulul pentru imagini (~0.6 GB)
./download-model.sh 9b    # opțional: modelul mic (~7.4 GB)
```
Necesită Docker Desktop (pentru interfață și căutare). Modelul de dictare (Whisper, ~0.5 GB) se descarcă singur la prima pornire.

## Utilizare
- **Pornire:** chatul principal e Chat Rapid (⌥Space; fereastra mare cu ⌘E). Open WebUI nu mai pornește automat:
  dublu-click pe `Chat Local.command` sau `./start-chat.sh --webui` → se deschide http://localhost:3000
- **Oprire:** `./stop-chat.sh`
- **Stare:** `./status.sh` (ce model e încărcat, memorie, servicii)
- **Schimbare model:** din lista de sus a interfeței (ex. *Asistent* = 27B, *Asistent rapid (9B)*).
  Doar un model stă în memorie; celălalt e descărcat automat (~5–10 s la schimbare).
- **Memorie eliberată automat:** după 15 min fără mesaje modelul iese din memorie; la următorul mesaj revine în ~1–5 s (9B) sau ~5–10 s (27B).
  Altă durată: `IDLE_MIN=30 ./start-chat.sh`.
- Context mai lung: `CTX_SIZE=65536 ./start-chat.sh` (mai multă memorie).

## Ce are interfața
- **Personaje:** Asistent (implicit), Asistent rapid (9B), Povestitor (scriere creativă/roleplay), Critic sincer.
  Poți adăuga altele în Workspace → Models, sau edita `src/setup_webui.py`.
- **Buton „Gândire”** lângă numele modelului: *Rapid* (răspuns imediat) sau *Gândește* (raționează înainte; mai lent, mai bun la probleme grele).
- **Căutare pe internet** (butonul de căutare din bara de mesaj) prin SearXNG local, cu surse citate.
- **Documente:** atașează un fișier și e trimis întreg modelului.
- **Imagini:** atașează o poză și modelul o descrie/analizează (doar 27B).
- **Voce:** 🎤 dictare cu Whisper local (offline, română inclusiv); 🔊 citire cu voce a răspunsurilor (vocile macOS);
  📞 modul *Call* pentru conversație vocală. Vocea românească: Settings → Audio → TTS Voice → *Ioana*.
- **Personalizare:** Settings → General → System Prompt; parametri (temperatură etc.) din iconița de setări a chat-ului.

## Întreținere
- `./backup.sh` — salvează conversațiile și setările în `backups/` (ultimele 10). Restaurare: `./backup.sh --restore backups/<fișier>.tgz`.
- `./update.sh --check` / `./update.sh` — actualizează llama.cpp, Open WebUI și SearXNG (face backup înainte; versiunea veche de llama.cpp rămâne pentru revenire).
- `./install-autostart.sh` / `./uninstall-autostart.sh` — pornire automată la login, fără să ocupe memorie până la primul mesaj.

## Detalii tehnice
- llama-server în **router mode** (`--models-preset logs/models.ini --models-max 1 --sleep-idle-seconds`), generat de `start-chat.sh`.
- **MTP (multi-token prediction):** 27B își ghicește singur următorii tokeni (`--spec-type draft-mtp`), ~1.6x mai rapid la aceeași calitate.
- KV cache q8_0, flash attention, context 32k. GPU-ul poate folosi ~18 GB din cei 24 GB.
