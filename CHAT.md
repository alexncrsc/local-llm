# Chat local necenzurat

Model: **Qwen3.8-27B abliterated** (cuantizare i1-IQ3_M, ~12.8 GB) rulat de llama.cpp pe GPU-ul Apple Silicon,
cu interfața **Open WebUI** în browser. Totul rulează local (porturi legate doar de 127.0.0.1).

## Instalare (o singură dată)
```bash
./install.sh          # llama.cpp (Metal) + dependențe
./download-model.sh   # modelul (~12.8 GB) + modulul pentru imagini (~0.6 GB); reia automat dacă se întrerupe
```
Necesită Docker Desktop (pentru interfață și căutare).

## Utilizare
- **Pornire:** dublu-click pe `Chat Local.command` sau `./start-chat.sh` → se deschide http://localhost:3000
- **Oprire:** `./stop-chat.sh`
- Model mic, mai rapid: `MODEL=9b ./start-chat.sh`
- Mai puțină memorie: `CTX_SIZE=16384 ./start-chat.sh`

## Ce are interfața
- **Personaje:** Asistent (implicit), Povestitor (scriere creativă/roleplay), Critic sincer.
  Poți adăuga altele în Workspace → Models, sau edita `src/setup_webui.py`.
- **Buton „Gândire”** lângă numele modelului: *Rapid* (răspuns imediat) sau *Gândește* (raționează înainte; mai lent, mai bun la probleme grele).
- **Căutare pe internet** (butonul de căutare din bara de mesaj) prin SearXNG local, cu surse citate.
- **Documente:** atașează un fișier și e trimis întreg modelului.
- **Imagini:** atașează o poză și modelul o descrie/analizează (doar cu modelul 27B).
- **Personalizare:** Settings → General → System Prompt; parametri (temperatură etc.) din iconița de setări a chat-ului.

## Memorie (24 GB unified memory)
Modelul + context 32k ocupă ~14–15 GB; GPU-ul poate folosi ~18 GB. Dacă sistemul încetinește, scade `CTX_SIZE`.
