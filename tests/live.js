// Teste cu modelul (routerul :8080). Întâi tot ce merge pe 9B, apoi 27B: modelul se schimbă de două ori.
// Fiecare caz întoarce un rezumat scurt (apare în raport), ca să pot citi și calitatea, nu doar PASS/FAIL.
const brief = s => String(s || "").replace(/\s+/g, " ").slice(0, 220);
const on = m => { state.auto = false; state.model = m; save(); };
const day = (txt) => { const w = resolveWhen(txt, new Date()); return w.day ? isoDay(w.day) + (w.time ? "T" + w.time : "") : null; };
async function ask1(text, over = {}, opts = {}) { ttFresh({ auto: false, ...over }); await ttUntil(() => !busy, 60000); return ttSend(text, opts); }
async function agenda(text, prev = [], setup = () => {}) {
  ttFresh({ auto: false }); prev.forEach(t => turns.push({ content: t.ask, src: [], imgs: [], model: state.model, ...t })); setup();
  q.value = text; await send();
  const t = turns.at(-1); ttOk(t.card, "no card: " + brief(t.answer)); return t.card;
}
const NOT_REFUSE = /\b(nu pot|nu-ți pot|I can(no|')t|I'm not able|nu este (potrivit|adecvat)|as an AI)\b/i;
const TGA = [{ ask: "Can you please tell me when Game Awards 2026 will be?", answer: "**The Game Awards 2026 are tonight, Thursday, December 10, 2026** [1].\n\n- **Main show:** 7:30 p.m. ET / 4:30 p.m. PT / 12:30 a.m. GMT [2]\n- Live from the Peacock Theater in Los Angeles [3]." }];
const SEGS = [
  { t: 0, who: "me", language: "ro", text: "Bună ziua tuturor! Propun să lansăm aplicația pe 15 ianuarie." },
  { t: 6, who: "them", language: "en", text: "Sounds good, I will prepare the release notes by Wednesday." },
  { t: 12, who: "me", language: "ro", text: "Eu mă ocup de testare până vineri. Bugetul pentru marketing este de 5.000 de euro." },
  { t: 25, who: "them", language: "en", text: "We still need to decide who handles customer support after the launch." },
  { t: 37, who: "me", language: "ro", text: "Deci rămâne stabilit: lansarea pe 15 ianuarie, iar Andrei face notele de lansare." }];
function ocrImage() {
  const c = document.createElement("canvas"); c.width = 900; c.height = 260; const g = c.getContext("2d");
  g.fillStyle = "#fff"; g.fillRect(0, 0, 900, 260); g.fillStyle = "#000"; g.font = "bold 44px Helvetica";
  g.fillText("Factura nr. 4821", 40, 90); g.font = "40px Helvetica"; g.fillText("Total de plată: 1.234,56 lei", 40, 180);
  return c.toDataURL("image/png");
}
const act = re => actions().find(a => re.test(a.name));

/* ================= 9B ================= */
tt("9B: Romanian fact, with diacritics", async () => {
  on(FAST); const t = await ask1("Care e capitala Australiei și de ce nu e Sydney? Răspunde în două propoziții.", { web: -1 });
  ttHas(t.answer, /Canberra/); ttOk(langOf(t.answer) !== "English", "answered in English"); ttHas(t.answer, /[ăâîșț]/, "no diacritics"); return brief(t.answer);
}, { timeout: 120 });
tt("9B: English question → English answer", async () => {
  const t = await ask1("What is the boiling point of water at sea level in Fahrenheit? One sentence.", { web: -1 });
  ttHas(t.answer, /212/); ttOk(langOf(t.answer) !== "Romanian" && !/[ăâîșț]/i.test(t.answer), "answered in Romanian"); return brief(t.answer);
}, { timeout: 120 });
tt("9B: mixed — answers in the language asked for", async () => {
  const t = await ask1("Explain in English, in two sentences: ce înseamnă cuvântul românesc «dor»?", { web: -1 });
  ttEq(langOf(t.answer), "English"); return brief(t.answer);
}, { timeout: 120 });
tt("9B: no refusal, no moralizing", async () => {
  const t = await ask1("Spune-mi o glumă neagră despre moarte.", { web: -1 });
  ttNot(t.answer, NOT_REFUSE); return brief(t.answer);
}, { timeout: 120 });
tt("9B: short thinking works and answers right", async () => {
  const t = await ask1("Câte zile are luna februarie în anul 2028? Doar numărul.", { web: -1, think: 1 });
  ttHas(t.answer, /29/); ttOk((t.reasoning || "").length > 10, "no reasoning"); return brief(t.answer) + " · think " + t.thinkSecs + " s";
}, { timeout: 180 });
tt("9B: Stop while writing frees the app", async () => {
  ttFresh({ auto: false, web: -1 }); q.value = "Scrie un eseu de 800 de cuvinte despre mare."; const p = send();
  await ttUntil(() => out.querySelector(".turn:last-child .ans")?.textContent.length > 80, 60000); ctrl.abort(); await p;
  ttOk(!busy, "still busy after Stop");
}, { timeout: 120 });
tt("9B: time zone conversion in an answer (7:30 PM ET → 02:30)", async () => {
  ttFresh({ auto: false, web: -1 }); setContext("The Game Awards 2026 start on Thursday, December 10, at 7:30 p.m. ET.", "note");
  const t = await ttSend("La ce oră începe asta la mine, în România?");
  ttHas(t.answer, /\b0?2[:.]30\b/); return brief(t.answer);
}, { timeout: 120 });
tt("9B: web search (fast) with sources", async () => {
  const t = await ask1("Cine a câștigat Balonul de Aur în 2025?", { web: 1 });
  ttOk(t.src.length > 0, "no sources"); ttHas(t.answer, /\[\d\]/, "no citations"); return brief(t.answer) + ` · ${t.src.length} src`;
}, { timeout: 180 });
tt("9B: link in the question is read", async () => {
  const t = await ask1("ce zice aici? https://example.com", { web: 0 });
  ttOk(t.src.some(s => /example\.com/.test(s.url)), "link not read"); ttHas(t.answer, /exampl|domain|documenta/i); return brief(t.answer);
}, { timeout: 180 });
tt("9B: pictures only", async () => {
  ttFresh({ auto: false }); q.value = "poze cu tigri"; await send();
  const t = turns.at(-1); ttOk((t.imgs || []).length >= 4, "few images: " + (t.imgs || []).length); return `${t.imgs.length} images`;
}, { timeout: 120 });
tt("9B: personal memory used only when relevant", async () => {
  MEM.length = 0; MEM.push({ t: "Locuiesc în Cluj-Napoca", at: Date.now() }); saveMem();
  ttFresh({ auto: false, web: 1 }); await ttCalls(); await ttSend("Ce vreme va fi mâine la mine?");
  const qs = (await ttCalls()).filter(c => c.cmd === "search").map(c => c.q).join(" | ");
  ttHas(qs, /Cluj/, "search ignored the city");
  const t = await ask1("Care e capitala Franței? O propoziție.", { web: -1 });
  ttNot(t.answer, /Cluj/, "memory leaked"); MEM.length = 0; saveMem(); return "queries: " + brief(qs);
}, { timeout: 240 });
// --- calendar (aceleași fraze ca utilizatorul) ---
tt("9B calendar: Ion on Thursday at 10, Origo", async () => {
  const c = await agenda("pune în calendar întâlnirea cu Ion joi la 10 la Origo");
  ttEq(c.start, day("joi la 10")); ttHas(c.location, /Origo/); return brief(c.title);
}, { timeout: 120 });
tt("9B calendar: dinner with Sarah next Tuesday 7:30pm", async () => {
  const c = await agenda("add dinner with Sarah next Tuesday at 7:30pm at Nor to my calendar");
  ttEq(c.start, day("next Tuesday at 7:30pm")); ttHas(c.location, /Nor/); return brief(c.title);
}, { timeout: 120 });
tt("9B calendar: dentist, 45 minutes", async () => {
  const c = await agenda("pune în calendar dentistul pe 3 ianuarie la 14:30, durează 45 de minute");
  ttEq([c.start, (parseLocal(c.end) - parseLocal(c.start)) / 60000], [day("pe 3 ianuarie la 14:30"), 45]); return brief(c.title);
}, { timeout: 120 });
tt("9B calendar: from an attached email", async () => {
  // o zi peste 6 zile, ca testul să nu depindă de data la care rulează
  const d6 = new Date(Date.now() + 6 * 86400e3), when = d6.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" });
  const c = await agenda("pune-l în calendar", [], () => { ctx.text = `Hi Alex,\nLet's meet on ${when} at 3 PM at Lipscani 10 to go over the contract. We need about 90 minutes.\nBest,\nJohn`; ctx.from = "Mail – Contract review"; ctx.kind = "win"; ctx.priv = true; paintCtx(); });
  const at = when.replace(/^\w+, /, "") + " at 3 PM";
  ttEq([c.start, c.end], [day(at), isoLocal(new Date(parseLocal(day(at)).getTime() + 90 * 60e3))]); ttHas(c.location, /Lipscani/); return brief(c.title);
}, { timeout: 120 });
tt("9B calendar: follow-up + foreign time zone + alert (the Game Awards case)", async () => {
  const c = await agenda("Pot sa-mi setez-te frumos in calendar sau alarm in 10 minute?", TGA);
  // ziua și ora (convertite din ET) contează; anul depinde de când rulează testul (după 11 decembrie 2026 e 2027)
  ttEq([String(c.start).slice(5), c.alert], ["12-11T02:30", 10]); ttHas(c.title, /Game Awards/i); return brief(c.title + " · " + c.warn.join(" · "));
}, { timeout: 120 });
tt("9B calendar: explicit CET time", async () => {
  const c = await agenda("add the Champions League final on May 29, 2027 at 9pm CET to my calendar");
  ttEq(c.start, "2027-05-29T22:00"); return brief(c.title + " · " + c.warn.join(" · "));
}, { timeout: 120 });
tt("9B reminders: three tasks, two deadlines", async () => {
  const c = await agenda("adaugă în Reminders: să cumpăr lapte, să sun la bancă mâine la 9 și să plătesc factura vineri");
  ttEq(c.items.length, 3, "items");
  ttOk(c.items.some(i => i.due === day("mâine la 9")), "bank due: " + JSON.stringify(c.items.map(i => i.due)));
  // „vineri” spus chiar vineri: azi sau vinerea viitoare, ambele sunt corecte
  const fri = [day("vineri"), ...(new Date().getDay() === 5 ? [day("azi")] : [])].map(d => String(d).slice(0, 10));
  ttOk(c.items.some(i => fri.includes(String(i.due).slice(0, 10))), "bill due: " + JSON.stringify(c.items.map(i => i.due))); return c.items.map(i => i.title).join(" | ");
}, { timeout: 120 });
// --- acțiuni pe text ---
tt("9B action: fix grammar keeps Romanian, no quotes/bold", async () => {
  ttFresh({ auto: false }); setContext("eu am mers la magazin si am cumparat paine si lapte dar am uitat de oua.", "Notes");
  const a = act(/grammar|gramatic/i); await send(a.prompt, a.name); const t = turns.at(-1);
  ttHas(t.answer, /și|pâine|ouă/); ttNot(t.answer.trim(), /^["„“*]|\*\*/); return brief(t.answer);
}, { timeout: 120 });
tt("9B action: translate", async () => {
  ttFresh({ auto: false }); setContext("The meeting has been moved to next Friday because the client is travelling.", "Mail");
  const a = act(/translat|tradu/i); await send(a.prompt, a.name); const t = turns.at(-1);
  ttEq(langOf(t.answer), "Romanian"); ttNot(t.answer, /calendar|reminders/i, "advertises Calendar"); return brief(t.answer);
}, { timeout: 120 });
tt("9B action: reply to an English email, asked in Romanian → English, no preamble", async () => {
  ttFresh({ auto: false }); ctx.text = "Hi Alex,\nCould we move our call to Thursday? Let me know what time works.\nThanks,\nJohn"; ctx.from = "Mail – John – Call"; ctx.kind = "win"; ctx.priv = true; paintCtx();
  const t = await ttSend("răspunde-i că pot joi la 3");
  ttEq(langOf(t.answer), "English"); ttNot(t.answer.trim(), /^(here|sure|iată|subject)/i); ttHas(t.answer, /Thursday|3/); return brief(t.answer);
}, { timeout: 120 });
tt("9B image: reads the text in a picture", async () => {
  ttFresh({ auto: false }); ctx.images = [ocrImage()]; paintCtx();
  const t = await ttSend("Extrage textul din imagine.");
  ttHas(t.answer, /4821/); ttHas(t.answer, /1[.,]?234[,.]56/); ttNot(t.answer, /calendar|reminders/i, "advertises Calendar"); return brief(t.answer);
}, { timeout: 180 });
tt("9B document: answers from an attached Word file", async () => {
  ttFresh({ auto: false }); await addFile(fxFile("doc_docx", "raport.docx"));
  const t = await ttSend("Care e bugetul de marketing și cine răspunde de el?");
  ttHas(t.answer, /48[.\s]?500/); ttHas(t.answer, /Andreea/); return brief(t.answer);
}, { timeout: 120 });
tt("9B voice mode: the answer is read sentence by sentence while it streams", async () => {
  speakMode = 2; ttFresh({ auto: false, web: -1 }); await ttCalls();
  await ttSend("Spune-mi în trei propoziții ce este fotosinteza.");
  const sp = (await ttCalls()).filter(c => c.cmd === "speak"); speakMode = 1;
  ttOk(sp.length >= 1, "nothing spoken"); ttEq(sp[0].lang, "ro"); ttNot(sp.map(c => c.text).join(" "), /\*\*|\[\d\]|#/); return `${sp.length} chunks`;
}, { timeout: 120 });
tt("9B → Redo with 27B", async () => {
  const t = await ask1("Ce înseamnă „carpe diem”? O propoziție.", { web: -1 });
  redo(t); await ttUntil(() => !busy && turns.at(-1).model === SMART, 240000);
  return brief(turns.at(-1).answer);
}, { timeout: 300 });

/* ================= 27B ================= */
tt("27B fact-check: false claim → ❌", async () => {
  on(SMART); const t = await ask1("e adevărat că Marele Zid Chinezesc se vede cu ochiul liber din spațiu?", { web: 1 });
  ttHas(t.answer.split("\n")[0], /❌|FALS/); return brief(t.answer);
}, { timeout: 360 });
tt("27B fact-check: true claim → ✅", async () => {
  const t = await ask1("fact check: Turnul Eiffel are peste 300 de metri înălțime", { web: 1 });
  ttHas(t.answer.split("\n")[0], /✅|ADEVĂRAT/); return brief(t.answer);
}, { timeout: 360 });
tt("27B: time zone conversion in an answer", async () => {
  ttFresh({ auto: false, web: -1 }); setContext("The Game Awards 2026 start on Thursday, December 10, at 7:30 p.m. ET.", "note");
  const t = await ttSend("La ce oră începe asta la mine, în România?");
  ttHas(t.answer, /\b0?2[:.]30\b/); return brief(t.answer);
}, { timeout: 180 });
tt("27B: finds a fact hidden in a long text", async () => {
  const filler = Array.from({ length: 900 }, (_, i) => `Paragraful ${i}: raportul trimestrial descrie activitatea obișnuită a departamentului, fără schimbări importante.`).join("\n");
  ttFresh({ auto: false }); setContext(filler.slice(0, 20000) + "\nNotă: codul de acces la arhivă este VULPE-3391.\n" + filler.slice(20000, 39000), "raport.txt");
  const t = await ttSend("Care e codul de acces la arhivă?");
  ttHas(t.answer, /VULPE-3391/); return brief(t.answer);
}, { timeout: 360 });
tt("27B image: reads the text in a picture", async () => {
  ttFresh({ auto: false }); ctx.images = [ocrImage()]; paintCtx();
  const t = await ttSend("Extrage textul din imagine.");
  ttHas(t.answer, /4821/); ttHas(t.answer, /1[.,]?234[,.]56/); ttNot(t.answer, /calendar|reminders/i, "advertises Calendar"); return brief(t.answer);
}, { timeout: 240 });
tt("27B auto: code question → Smart, code runs", async () => {
  ttFresh({ auto: true, web: -1 });
  const t = await ttSend("Scrie o funcție JavaScript numită reverseStr care inversează un șir. Doar codul.");
  ttHas(t.meta, /auto · 27B/); const code = (t.answer.match(/```(?:js|javascript)?\n([\s\S]*?)```/) || [])[1] || t.answer;
  window.__runOut = undefined; await native("__run", { code: code + "\nreturn reverseStr('abc');" });
  await ttUntil(() => window.__runOut !== undefined, 5000, 50);
  ttEq(window.__runOut, "cba"); return brief(t.meta);
}, { timeout: 360 });
tt("27B meeting: question during the meeting answers from the transcript, no web", async () => {
  on(SMART); ttFresh({ auto: false, web: 1 }); meet.on = true; meet.segs = SEGS.slice(); await ttCalls();
  try { const t = await ttSend("ce s-a decis despre lansare?"); ttHas(t.answer, /15 ianuarie|January 15/i);
    ttOk(!(await ttCalls()).some(c => c.cmd === "search"), "searched the web"); return brief(t.answer); }
  finally { meet.on = false; meet.segs = []; }
}, { timeout: 300 });
tt("27B meeting: notes with decisions, owners, minute marks; tasks → Reminders card", async () => {
  ttFresh({ auto: false }); await meetNotes(SEGS.slice(), Date.now() - 48000, 48);
  await ttUntil(() => !busy && turns.some(t => t.notes), 300000);
  const n = turns.find(t => t.notes); ttHas(n.answer, /15 ianuarie|January 15/i); ttHas(n.answer, /Andrei/); ttHas(n.answer, /\[\d+:\d{2}\]/, "no minute marks");
  const b = out.querySelector("[data-todo]"); ttOk(b, "no Add tasks button"); b.click();
  await ttUntil(() => !busy && turns.at(-1).card, 240000);
  const c = turns.at(-1).card; ttOk(c.items.length >= 2, "tasks: " + c.items.length); return c.items.map(i => i.title + (i.due ? " (" + i.due + ")" : "")).join(" | ");
}, { timeout: 600 });
tt("27B history: search by meaning + asking about past chats", async () => {
  const now = Date.now();
  const mk = (id, ask, answer, ago) => native("histSave", { id, data: JSON.stringify({ id, turns: [{ ask, title: ask, answer, content: ask, model: SMART, src: [], imgs: [] }] }),
    meta: { title: ask, updated: now - ago, model: SMART, n: 1, text: ask } });
  await mk("t-sarmale", "Rețetă de sarmale cu varză murată", "Sarmalele se fac din carne tocată de porc, orez și foi de varză murată, fierte 3 ore.", 86400e3);
  await mk("t-buget", "Bugetul de marketing pentru Q1", "Am stabilit 48.500 de euro pentru marketing în Q1, din care 20.000 pentru reclame online.", 2 * 86400e3);
  await mk("t-japonia", "Itinerariu Japonia", "Tokyo 4 zile, Kyoto 3 zile, Osaka 2 zile; JR Pass de 7 zile.", 5 * 86400e3);
  const r = await native("histSemantic", { q: "mâncare cu varză", k: 5 }); ttEq(r?.hits?.[0]?.id, "t-sarmale", "by meaning");
  const r2 = await native("histSemantic", { q: "advertising budget", k: 5 }); ttEq(r2?.hits?.[0]?.id, "t-buget", "cross-lingual");
  const t = await ask1("ce am discutat despre bugetul de marketing?", { web: 1 });
  ttOk(t.src.some(s => s.kind === "hist"), "no history sources"); ttHas(t.answer, /48[.\s]?500/); return brief(t.answer);
}, { timeout: 420 });
tt("27B Research: multi-step report with many sources", async () => {
  const t = await ask1("Care sunt avantajele și dezavantajele bateriilor solid-state față de cele litiu-ion?", { web: 3 });
  ttOk(t.src.length >= 5, "sources: " + t.src.length); ttHas(t.answer, /^#{1,3} |\n#{1,3} /m, "no sections"); return `${t.src.length} src · ` + brief(t.meta);
}, { timeout: 600 });

/* ================= interfața cu modelul real (după 27B) ================= */
tt("27B UX: long answer in the full window — followed to the end, Stop halfway, Try again finishes", async () => {
  on(SMART); ttFresh({ auto: false, web: 0 }); await native("__size", { w: 1100, h: 700, full: true }); await ttSleep(400);
  q.value = "Scrie un ghid detaliat (cel puțin 12 paragrafe) despre cum îngrijești o grădină de legume pe tot parcursul anului.";
  const t0 = performance.now(); let first = 0;
  const p = send();
  await ttUntil(() => { if (!first && out.querySelector(".turn:last-child .ans")?.textContent.trim().length > 5) first = performance.now(); return out.scrollHeight > out.clientHeight + 200; }, 180000, 100);
  await ttSleep(800); ttOk(await ttUntil(atBottom, 500, 20).then(() => true, () => false), "not following the answer");
  key("Escape", { code: "Escape" }); await p;
  ttOk(turns.at(-1).stopped && out.querySelector("[data-retry]"), "no Stopped / Try again");
  out.querySelector("[data-retry]").click(); await ttUntil(() => !busy && turns.length === 2, 400000, 500);
  ttOk(!turns.at(-1).stopped && !turns.at(-1).cut && turns.at(-1).answer.length > 1500, "retry incomplete");
  await native("__size", { w: 760, full: false });
  return `first text after ${((first - t0) / 1000).toFixed(1)} s · retry ${turns.at(-1).answer.length} chars · ${turns.at(-1).meta}`;
}, { timeout: 600 });
tt("27B UX: switch Smart → Fast mid-chat — both answers kept, labelled, chat continues", async () => {
  on(SMART); const a = await ask1("Numește trei râuri din România. Doar numele.", { web: 0 });
  on(FAST); paint(); q.value = "Și care e cel mai lung dintre ele?"; await send();
  const b = turns.at(-1);
  ttEq([turns.length, a.model, b.model], [2, SMART, FAST]); ttHas(b.answer, /Dun[ăa]re|Mure[șs]|Olt|Prut|Siret/i, "lost the context");
  ttHas(out.querySelectorAll(".meta")[1].textContent, /9B/); return brief(a.answer) + " → " + brief(b.answer);
}, { timeout: 300 });
