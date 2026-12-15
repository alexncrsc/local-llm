# Cum pornești chatul local

Toate comenzile se rulează în **Terminal**, din folderul proiectului:

```
cd ~/Documents/local-llm
```

---

## 1. Pornire

**Chatul principal e Chat Rapid:** ⌥Space oriunde (fereastra mică), iar în ea ⌘E sau butonul ⤢ pentru fereastra mare
(chaturile în stânga). Serverul de modele și căutarea pornesc singure la login (`./start-chat.sh` le pornește manual).

**Open WebUI (chatul vechi din browser)** nu mai pornește automat. Când îl vrei: dublu-click pe `Chat Local.command`,
iconița Chat Rapid → „Open WebUI in the browser (old chat)”, sau din Terminal:
```
./start-chat.sh --webui
```

Se deschide singur în browser la **http://localhost:3000**.
Dacă nu se deschide, intră manual la adresa de mai sus.

> Docker Desktop trebuie să fie instalat. Scriptul îl pornește singur dacă e oprit.

---

## 1b. Chat Rapid: ⌥Space și iconița din bara de sus

Instalare (o singură dată, pornește apoi singur la login):

```bash
./install-quick.sh
```

- **⌥Space** (Option+Space) oriunde: fereastră de întrebări rapide. Alegi 9B/27B, Internet, Gândire.
  Enter trimite, Esc ascunde, ⌘N conversație nouă, ⌘I internet, ⌘T nivel gândire (oprită/scurtă/medie/lungă; click pe Gândire le arată), ⌘1/⌘2 model.
- **Iconița ✨ din dreapta-sus** (lângă Docker): pornești modelul 9B sau 27B, îl oprești ca să
  eliberezi memoria, sau oprești/pornești tot serverul.
- **Fereastra** se mută trăgând de marginea de sus și se micșorează din colțul dreapta-jos.
- **Internet** (⌘I): **Auto** (implicit: caută doar când întrebarea cere informații actuale) → oprit →
  rapid (fragmente) → profund (pagini întregi). **Research** (⌘R) și **Doar poze** (⌘P) au butoane separate.
- **+** (⌘O): adaugă imagini sau documente (PDF, Word, text) în conversație. **Creionul** din dreapta sus (⌘N): conversație nouă.
- **Text selectat**: selectezi text oriunde, apeși ⌥Space → Explică / Tradu / Rezumă / Corectează (⌥1…⌥9).
- **⌃⌥Space** (Control+Option+Space) cu text selectat: textul intră în chat ca input, fără să se trimită.
- **Pagina din browser (⌘L)**: ⌥Space din Safari/Chrome → „+ page: …” → click sau „rezumă pagina asta”. Linkurile lipite în întrebare sunt citite automat.
- **Orice fereastră (⌘L)**: ⌥Space din WhatsApp, Mail, Terminal, VS Code… → „+ window: …” → „răspunde la mesajul ăsta”,
  „ce înseamnă eroarea asta?” (se atașează singur), apoi ⌘↵ pune răspunsul înapoi. Când Accessibility nu ajunge, folosește OCR
  local (o dată: Settings › Privacy & Security › Screen & System Audio Recording › Chat Rapid). Parolele nu se citesc niciodată.
- **Sarcini programate (⌘J)**: „în fiecare dimineață la 8 trimite-mi 5 știri despre AI” sau „la fiecare 3 ore verifică prețul la X
  și anunță-mă dacă e sub Y” → rulează singure, rezultatul vine ca notificare și rămâne în istoric (⌘Y).
  Mementouri: „amintește-mi peste 20 de minute să…” / „remind me tomorrow at 9 to…” → notificare la ora exactă,
  chiar dacă Chat Rapid e închis. O rulare automată eșuată se reia singură peste 10 minute (de cel mult 2 ori).
- **Fact-check (⌘⇧F, butonul scut ✓)**: ce ai scris, textul selectat sau ultimul răspuns → „✅ ADEVĂRAT / ❌ FALS…” + de ce,
  cu surse de pe internet. Sau scrii „e adevărat că…?”.
- **Ședințe (⌘⇧M)**: butonul ⏺, meniul ✨ sau „începe ședința” → înregistrează microfonul tău (Me) și sunetul apelului (Them:
  Zoom, Meet, Teams…), transcrise local. În timpul ședinței: „ce a zis despre buget?”. **■ Stop → notes**: transcrierea
  întreagă și notițele (decizii, sarcini, cifre, întrebări deschise) într-o conversație nouă, în limba ședinței.
  Prima dată: Privacy & Security › Microphone și › Screen & System Audio Recording › Chat Rapid. Sunetul nu se salvează nicăieri.
- **Calendar și Reminders**: „pune în calendar întâlnirea cu Ion joi la 10”, „adaugă în Reminders să sun la bancă mâine
  la 9” sau, cu un email atașat, „pune-l în calendar” → un card cu detaliile, pe care le poți schimba. Se salvează doar după
  **Add**, apoi ai Undo. Sub notițele unei ședințe: **Add tasks to Reminders**. Prima dată macOS cere permisiunea
  (la Calendar doar de adăugare).
- **Citire cu voce (⌘⇧R)**: „Read aloud” sub răspuns îl citește offline, cu vocile macOS (Esc oprește). Dacă întrebi ținând
  ⌥Space, răspunsul se citește singur; meniul ✨ › Read answers aloud: Off / After questions asked by voice / Always.
- **Memorie (⌘M)**: „ține minte că …” în chat salvează un fapt despre tine; „uită …” îl scoate; panoul ⌘M le arată pe toate.
  Prima dată: meniul ✨ → „Preia textul selectat” și permiți Chat Rapid la Privacy › Accessibility.
- **Răspunsul înapoi**: butonul „Înlocuiește în …” sau **⌘↵** pune răspunsul direct în aplicația de unde
  a venit textul. **⌘,** (sau ⚡) = acțiunile tale; bifa „↩ auto” le face să înlocuiască singure textul.
- **Lucru în fundal**: poți ascunde fereastra; primești notificare când răspunsul e gata.
- **Imagini**: ⌘V, trage în fereastră sau ⌘⇧S (captură de ecran); le văd ambele modele.
- **Model: Auto · Fast · Smart (⌘0/⌘1/⌘2)**: Auto alege singur 9B sau 27B la fiecare întrebare (27B pentru cod, matematică,
  fact-check, ședințe, Research, texte lungi); sub răspuns vezi „auto · 27B” și, cu mouse-ul pe el, de ce.
- **Istoric (⌘Y)**: caută și după sens („mâncare cu varză” găsește rețeta de sarmale), și pe perioade („buget săptămâna
  trecută”). Sau întrebi direct: „ce am discutat ieri despre buget?” → răspuns din conversațiile salvate, cu surse.
  Necesită o dată `./download-model.sh embed` (~0.3 GB).
- **Tab+⌥+Space (sau ⌥⇧Space), de oriunde**: decupezi o zonă din ecran și apare direct în chat, atașată.
- **Imagini în răspuns**: la „cum arată…”, „poze cu…”, „logo”, „hartă”, „cine e…” apar câteva imagini de pe internet deasupra răspunsului; click = mărește.
- **Butoanele** sunt iconițe: ține mouse-ul pe una ca să vezi ce face. Toate scurtăturile: iconița ⌨ sau **⌘/**. Research = **⌘R**, Doar poze = **⌘P**.
- **Doar poze**: scrie „poze cu …” (scurt, fără „?”) sau apasă butonul cu poza (⌘P): primești doar imagini, fără descriere.
- **Dictare**: ține apăsat **⌥Space**, vorbește, eliberează: întrebarea se trimite singură.
- **Dictare în orice aplicație**: ține apăsat **⌥ din dreapta**, vorbește, eliberează: textul e scris unde e cursorul (meniul ✨ o pornește/oprește).
  (Ține ⌥ în fereastră sau 🎤 ca doar să scrii textul. Instalare pe Mac nou: `./install-quick.sh --voice`.)
- **Istoric** (⌘Y): conversațiile se salvează singure; le cauți și le continui.
- După ce modifici `quick/`, rulează din nou `./install-quick.sh`. Dezinstalare: `./install-quick.sh --remove`.

## 2. Alegerea modelului (din interfață, fără Terminal)

Sus, în lista de modele, alegi:

| În listă | Model | Viteză | Memorie | Imagini |
|---|---|---|---|---|
| **Asistent** / Povestitor / Critic sincer | 27B | ~17–29 tokeni/s | ~16 GB | da |
| **Asistent rapid (9B)** | 9B | ~33 tokeni/s | ~9 GB | da |

Când schimbi modelul, cel vechi iese singur din memorie (durează ~5–10 secunde).
După **15 minute fără mesaje**, modelul eliberează memoria; la următorul mesaj revine în ~1–5 secunde (9B) sau ~5–10 secunde (27B).

---

## 3. Oprire și stare

```
./stop-chat.sh      # oprește tot și eliberează memoria
./status.sh         # ce model e încărcat, câtă memorie e folosită
```

---

## 4. Pornire automată la login (opțional)

```
./install-autostart.sh      # activează
./uninstall-autostart.sh    # dezactivează
```

Chatul pornește singur la login, dar modelul nu ocupă memorie până nu scrii primul mesaj.
Apeși ⌥Space (Chat Rapid). Open WebUI (http://localhost:3000) nu pornește la login; vezi secțiunea 1.
Prima dată macOS poate întreba dacă „Chat Local Autostart” are voie la folderul Documente → **Permite**.

---

## 5. Backup și actualizări

```
./backup.sh                                  # salvează conversațiile în backups/
./backup.sh --restore backups/<fișier>.tgz   # restaurează
./update.sh --check                          # vezi dacă există versiuni noi
./update.sh                                  # actualizează tot (face backup înainte)
```

---

## 6. Setări opționale la pornire

```
MODEL=9b ./start-chat.sh         # pregătește modelul mic în loc de 27B
CTX_SIZE=65536 ./start-chat.sh   # context mai lung, pentru documente mari (mai multă memorie)
IDLE_MIN=30 ./start-chat.sh      # eliberează memoria după 30 min în loc de 15
```

(Dacă chatul rulează deja, dă întâi `./stop-chat.sh`.)

---

## 7. Prima instalare (doar pe un Mac nou, după `git clone`)

```
./install.sh               # descarcă llama.cpp și pregătește căutarea
./download-model.sh        # modelul 27B (~13 GB); se reia singur dacă pică netul
./download-model.sh 9b     # opțional: modelul mic (~7.4 GB)
./start-chat.sh
```

---

## 8. Dacă ceva nu merge

```
./status.sh                       # ce rulează
tail -f logs/llama-server.log     # ce face modelul
./stop-chat.sh && ./start-chat.sh # repornire completă
```

**Mac-ul merge greu / memorie plină:** închide aplicațiile grele sau alege **Asistent rapid (9B)**.

---

## În interfață

- **Gândire**: din meniul de lângă numele modelului alegi *Rapid* sau *Gândește* (mai lent, mai atent la probleme grele).
- **Căutare pe internet**: butonul de căutare de sub caseta de mesaj.
- **Documente și imagini**: butonul **+** (⌘O) sau trage fișierul în chat (imaginile doar cu 27B).
- **Voce**: 🎤 dictezi mesajul, 🔊 asculți răspunsul, 📞 conversație vocală.
  Voce românească: Settings → Audio → TTS Voice → **Ioana**.

Ghidul complet e în `CHAT.md`, lista funcțiilor în `FEATURES.txt`.
