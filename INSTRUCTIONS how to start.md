# Cum pornești chatul local

Toate comenzile se rulează în **Terminal**, din folderul proiectului:

```
cd ~/Documents/local-llm
```

---

## 1. Pornire

**Cel mai simplu:** dublu-click pe `Chat Local.command` în Finder. Pornește modelul mare.

**Din Terminal, cu modelul mare (27B, implicit):**
```
./start-chat.sh
```

**Din Terminal, cu modelul mic (9B, mai rapid):**
```
MODEL=9b ./start-chat.sh
```

Chatul se deschide singur în browser la **http://localhost:3000**.
Dacă nu se deschide, intră manual la adresa de mai sus.

> Docker Desktop trebuie să fie instalat. Scriptul îl pornește singur dacă e oprit.

---

## 2. Oprire

```
./stop-chat.sh
```

Eliberează memoria ocupată de model (~16 GB pentru 27B).

---

## 3. Schimbare model

```
./stop-chat.sh
MODEL=9b ./start-chat.sh      # trece pe modelul mic
```

```
./stop-chat.sh
./start-chat.sh               # înapoi pe modelul mare
```

Conversațiile și setările rămân salvate. Reîncarcă pagina din browser.

| Model | Viteză | Memorie | Imagini | Calitate |
|---|---|---|---|---|
| 27B (implicit) | ~13 tokeni/s | ~16 GB | da | foarte bună |
| 9B (`MODEL=9b`) | ~33 tokeni/s | ~9 GB | nu | bună |

---

## 4. Setări opționale

**Context mai mare, pentru documente lungi** (folosește mai multă memorie):
```
./stop-chat.sh
CTX_SIZE=65536 ./start-chat.sh
```

---

## 5. Prima instalare (doar pe un Mac nou, după `git clone`)

```
./install.sh             # descarcă llama.cpp și pregătește SearXNG
./download-model.sh      # descarcă modelul 27B (~13 GB); se reia singur dacă pică netul
./start-chat.sh
```

---

## 6. Dacă ceva nu merge

**Vezi ce face modelul (log):**
```
tail -f logs/llama-server.log
```

**Verifică dacă serverul modelului rulează:**
```
curl http://127.0.0.1:8080/health
```

**Repornire completă:**
```
./stop-chat.sh
docker compose restart open-webui searxng
./start-chat.sh
```

**Mac-ul merge greu / memorie plină:** închide aplicațiile grele sau treci pe `MODEL=9b`.

---

## În interfață

- **Personaje** (sus, lângă numele modelului): *asistent*, *povestitor*, *critic*.
- **Gândire**: din meniul de lângă mesaj alegi *rapid* sau *gândește* (mai lent, dar mai atent la probleme grele).
- **Căutare pe internet**: butonul 🌐 de sub caseta de mesaj.
- **Documente și imagini**: butonul **+** sau trage fișierul în chat. Imaginile merg doar cu modelul 27B.

Ghidul complet e în `CHAT.md`.
