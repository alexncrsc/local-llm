// Teste fără model: rutare, date și ore, carduri, istoric, citire cu voce, confidențialitate, siguranța HTML.
// Ziua de referință: joi, 10 decembrie 2026, 21:30 (ora României).
const NOW = new Date(2026, 11, 10, 21, 30);
const D = d => d ? isoDay(d) : null;

/* ---------- rutare: ce face aplicația cu o frază (prin send(), ca din câmpul de scris) ---------- */
async function route(text) {
  ttFresh();
  let kind = null;
  const orig = window.agendaFlow;
  window.agendaFlow = async k => { kind = k; };
  const nT = TASKS.length, nM = MEM.length;
  try { q.value = text; await send(); } finally { window.agendaFlow = orig; }
  const t = turns.at(-1);
  let r = kind || (TASKS.length > nT ? (TASKS.at(-1).remind ? "remind" : "task") : MEM.length !== nM ? "memory" : t?.memo ? "memo" : "chat");
  if (TASKS.length > nT) { TASKS.length = nT; saveTasks(); }
  return r;
}
const ROUTES = [
  ["Pot sa-mi setez-te frumos in calendar sau alarm in 10 minute?", "event"],
  ["pune în calendar întâlnirea cu Ion joi la 10 la Origo", "event"],
  ["pune-l in calendar", "event"],
  ["Poți să-mi pui în calendar meciul de sâmbătă?", "event"],
  ["adaugă în calendar dentistul pe 3 ianuarie la 14:30", "event"],
  ["programează o întâlnire cu Ana mâine la 11", "event"],
  ["trece în calendar ziua Mariei pe 5 martie", "event"],
  ["setează-mi în calendar sala de sport luni la 7 dimineața", "event"],
  ["add dinner with Sarah next Tuesday at 7:30pm to my calendar", "event"],
  ["can you add it to my calendar?", "event"],
  ["schedule a meeting with Tom on Friday at 3", "event"],
  ["adaugă în Reminders să sun la bancă mâine la 9", "todo"],
  ["pune pe lista de sarcini: lapte, pâine, ouă", "todo"],
  ["add buy milk to my reminders", "todo"],
  ["amintește-mi peste 20 de minute să scot rufele", "remind"],
  ["pune-mi o alarmă în 10 minute", "remind"],
  ["remind me tomorrow at 9 to pay the bill", "remind"],
  ["set a timer for 5 minutes", "remind"],
  ["în fiecare dimineață la 8 trimite-mi 5 știri despre AI", "task"],
  ["ține minte că îmi place cafeaua fără zahăr", "memory"],
  ["Cum adaug ceva în calendar?", "chat"],
  ["ce am în calendar mâine?", "chat"],
  ["ce este calendarul gregorian?", "chat"],
  ["Ce e mai bun, Google Calendar sau Apple Calendar?", "chat"],
  ["remind me what we said about the budget", "chat"],
  ["pune-mi o întrebare grea de logică", "chat"],
  ["Când e The Game Awards?", "chat"],
];
for (const [text, want] of ROUTES) tt(`routing: „${text}” → ${want}`, async () => ttEq(await route(text), want), { timeout: 20 });
tt("routing: „uită ce am zis, explică altfel” inside a chat → chat", async () => {
  ttFresh(); turns.push({ ask: "explică relativitatea", content: "explică relativitatea", answer: "E o teorie…", model: FAST, src: [], imgs: [] });
  let r = "chat"; const orig = window.agendaFlow; window.agendaFlow = async k => { r = k; };
  const n = MEM.length; q.value = "uită ce am zis, explică altfel"; await send(); window.agendaFlow = orig;
  ttOk(MEM.length === n && !turns.at(-1).memo, "treated as a command: " + turns.at(-1).answer);
}, { timeout: 20 });
tt("routing: meeting start/stop phrases", () => {
  for (const s of ["începe ședința", "start the meeting", "pornește înregistrarea ședinței"]) ttOk(RE_MEET_START.test(s), s);
  for (const s of ["cum încep o ședință bună?", "ședința de ieri a fost lungă"]) ttOk(!RE_MEET_START.test(s), s);
});

/* ---------- alegerea automată a modelului ---------- */
function pick(o, setup = {}) {
  const keep = { statuses, sees, memNow, turns: turns.slice() };
  statuses = setup.statuses || { [FAST]: "unloaded", [SMART]: "unloaded" };
  sees = setup.sees || { [FAST]: true, [SMART]: true };
  memNow = setup.mem || null;
  turns.length = 0; (setup.prev || []).forEach(m => turns.push({ model: m, ask: "x", answer: "y" }));
  try { return pickModel(o); } finally { statuses = keep.statuses; sees = keep.sees; memNow = keep.memNow; turns.length = 0; keep.turns.forEach(t => turns.push(t)); }
}
const M = r => LABEL[r.model];
tt("auto model: quick questions → Fast", () => {
  for (const q of ["ce faci?", "care e codul poștal din Cluj?", "programare la dentist mâine", "Când e The Game Awards?", "tradu: bună dimineața"])
    ttEq(M(pick({ question: q })), LABEL[FAST], q);
});
tt("auto model: hard work → Smart", () => {
  ttEq(M(pick({ question: "scrie o funcție în python care sortează o listă" })), LABEL[SMART], "code");
  ttEq(M(pick({ question: "x", think: 2 })), LABEL[SMART], "think medium");
  ttEq(M(pick({ question: "x", research: true })), LABEL[SMART], "research");
  ttEq(M(pick({ question: "x", fact: true })), LABEL[SMART], "fact");
  ttEq(M(pick({ question: "x", notes: true })), LABEL[SMART], "notes");
  ttEq(M(pick({ question: "x", ctxLen: 13000 })), LABEL[SMART], "long ctx");
  ttEq(M(pick({ question: "a".repeat(700) })), LABEL[SMART], "long question");
});
tt("auto model: images, stickiness, loaded model, memory pressure", () => {
  ttEq(M(pick({ question: "ce e în poză?", imgs: 1 })), LABEL[FAST], "fast sees");
  ttEq(M(pick({ question: "ce e în poză?", imgs: 1 }, { sees: { [SMART]: true } })), LABEL[SMART], "fast blind");
  ttEq(M(pick({ question: "ok" }, { prev: [SMART] })), LABEL[SMART], "chat on smart");
  ttEq(M(pick({ question: "ok" }, { statuses: { [FAST]: "unloaded", [SMART]: "loaded" } })), LABEL[SMART], "smart loaded");
  const t = pick({ question: "scrie un script bash" }, { mem: { pressure: 2 } });
  ttEq([M(t), !!t.tight], [LABEL[FAST], true], "tight");
  ttEq(M(pick({ question: "scrie un script bash" }, { mem: { pressure: 2 }, statuses: { [FAST]: "unloaded", [SMART]: "loaded" } })), LABEL[SMART], "tight but loaded");
});

/* ---------- internet Auto: reguli fără model ---------- */
tt("web auto: local vs web", async () => {
  const s = new AbortController().signal;
  ttEq(await autoWeb("scrie o poezie despre toamnă", false, FAST, s), 0, "poem");
  ttEq(await autoWeb("explică ce e fotosinteza", false, FAST, s), 0, "explain");
  ttOk(await autoWeb("care e prețul la bitcoin azi", false, FAST, s) >= 1, "price");
  ttEq(await autoWeb("compară iPhone 17 vs Pixel 10 în 2026", false, FAST, s), 2, "deep compare");
});
tt("pics only", () => {
  ttOk(picsOnly("poze cu tigri"), "tigers");
  ttOk(!picsOnly("poze cu tigri și spune-mi unde trăiesc"), "+text");
  ttOk(!picsOnly("cum arată un tigru?"), "question");
});

/* ---------- date și ore ---------- */
tt("dates: resolveWhen", () => {
  const W = t => { const w = resolveWhen(t, NOW); return [D(w.day), w.time]; };
  ttEq(W("joi la 10"), ["2026-12-17", "10:00"], "joi");
  ttEq(W("mâine la 9:30"), ["2026-12-11", "09:30"], "mâine");
  ttEq(W("poimâine seara la 8"), ["2026-12-12", "20:00"], "poimâine seara");
  ttEq(W("pe 3 ianuarie la 2 și jumătate"), ["2027-01-03", "14:00"], "3 ian");
  ttEq(W("marți săptămâna viitoare la 3"), ["2026-12-15", "15:00"], "marți viitoare");
  ttEq(W("on Dec 24 at 7pm"), ["2026-12-24", "19:00"], "Dec 24");
  ttEq(W("15.01 la 9 dimineața"), ["2027-01-15", "09:00"], "15.01");
  ttEq(W("la 9.05"), [null, "09:05"], "9.05 is a time");
  ttEq(W("vineri la prânz"), ["2026-12-11", "12:00"], "prânz");
  ttEq(W("next Tuesday at 7:30pm"), ["2026-12-15", "19:30"], "next Tuesday");
  ttEq(W("azi la 23"), ["2026-12-10", "23:00"], "azi 23");
  ttEq(W("am două întâlniri în mai multe zile"), [null, null], "mai multe");
});
tt("dates: reminders in N minutes", () => {
  const m = s => Math.round((onceTime(s) - Date.now()) / 60000);
  ttEq(m("peste 20 de minute"), 20); ttEq(m("în 2 ore"), 120); ttEq(m("peste o oră"), 60); ttEq(m("peste jumătate de oră"), 30);
});
tt("dates: nextRun (daily, weekdays, weekly, DST)", () => {
  const nr = (t, d) => new Date(nextRun(t, d.getTime()));
  ttEq(isoLocal(nr({ every: "day", at: "08:00" }, NOW)), "2026-12-11T08:00", "day");
  ttEq(isoLocal(nr({ every: "weekdays", at: "08:00" }, new Date(2026, 11, 11, 21))), "2026-12-14T08:00", "weekdays skip weekend");
  ttEq(isoLocal(nr({ every: "week", dow: 1, at: "09:00" }, NOW)), "2026-12-14T09:00", "weekly monday");
  ttEq(nr({ every: "hours", hours: 3 }, NOW).getTime() - NOW.getTime(), 3 * 3600e3, "every 3h");
  ttEq(nextRun({ every: "once", when: NOW.getTime() - 1 }, NOW.getTime()), 0, "once past");
  ttEq(isoLocal(nr({ every: "day", at: "08:00" }, new Date(2027, 2, 27, 21))), "2027-03-28T08:00", "DST spring");
  ttEq(isoLocal(nr({ every: "day", at: "08:00" }, new Date(2027, 9, 30, 21))), "2027-10-31T08:00", "DST autumn");
});
tt("dates: history periods", () => {
  const r = t => { const x = histRange(t, NOW); return x.from != null ? [D(new Date(x.from)), D(new Date(x.to - 1))] : null; };
  ttEq(r("ce am discutat ieri despre buget"), ["2026-12-09", "2026-12-09"], "ieri");
  ttEq(r("buget săptămâna trecută"), ["2026-11-30", "2026-12-06"], "last week");
  ttEq(r("ce am zis în noiembrie"), ["2026-11-01", "2026-11-30"], "noiembrie");
  ttEq(r("what did we say last week"), ["2026-11-30", "2026-12-06"], "last week en");
  ttEq(r("ce am zis în mai multe conversații"), null, "mai multe");
});
tt("time zones: ET/PT/GMT/offsets/IANA → local", () => {
  const z = (iso, tz) => isoLocal(fromZone(parseLocal(iso), tzOf(tz)));
  ttEq(z("2026-12-10T19:30", "ET"), "2026-12-11T02:30", "ET");
  ttEq(z("2026-12-10T16:30", "PT"), "2026-12-11T02:30", "PT");
  ttEq(z("2026-12-11T00:30", "GMT"), "2026-12-11T02:30", "GMT");
  ttEq(z("2026-12-11T01:30", "UTC+1"), "2026-12-11T02:30", "UTC+1");
  ttEq(z("2026-07-04T20:00", "America/New_York"), "2026-07-05T03:00", "EDT summer");
  ttEq(z("2026-12-10T19:30", "Eastern Time"), "2026-12-11T02:30", "Eastern Time");
  ttEq(z("2027-05-30T21:00", "CET"), "2027-05-30T22:00", "CET summer = CEST");
  ttEq([tzOf(""), tzOf("local"), tzOf("Mars")], [null, null, null], "unknown");
});
tt("alerts from text", () => {
  ttEq(alertOf("Pot sa-mi setez-te frumos in calendar sau alarm in 10 minute?"), 10);
  ttEq(alertOf("pune în calendar cu 15 minute înainte"), 15);
  ttEq(alertOf("cu o oră înainte"), 60);
  ttEq(alertOf("add it with an alert 2 hours before"), 120);
  ttEq(alertOf("pune în calendar și pune-mi o alarmă"), 10);
  ttEq(alertOf("pune în calendar întâlnirea joi la 10"), -1);
});

/* ---------- calendar: corecțiile pe ce întoarce modelul ---------- */
tt("calendar fix: foreign zone + alert", () => {
  const f = agendaFix("event", { title: "The Game Awards 2026", start: "2026-12-10T19:30", end: "2026-12-10T22:30", allDay: false, location: "", notes: "", tz: "ET" },
    "Pot sa-mi setez-te frumos in calendar sau alarm in 10 minute?", NOW);
  ttEq([f.start, f.end, f.alert], ["2026-12-11T02:30", "2026-12-11T05:30", 10]);
  ttHas(f.warn.join(" "), /ET → 02:30/);
});
tt("calendar fix: typed day/time win over the model", () => {
  const f = agendaFix("event", { title: "Ion", start: "2026-12-18T09:00", end: "", allDay: false, location: "", notes: "", tz: "" }, "pune în calendar întâlnirea cu Ion joi la 10", NOW);
  ttEq([f.start, f.end], ["2026-12-17T10:00", "2026-12-17T11:00"]);
});
tt("calendar fix: past date → next year; all-day; no date", () => {
  const a = agendaFix("event", { title: "X", start: "2026-11-01T10:00", end: "", allDay: false, location: "", notes: "", tz: "" }, "pune în calendar", NOW);
  ttEq(a.start, "2027-11-01T10:00", "past → next year");
  const b = agendaFix("event", { title: "X", start: "2026-12-20", end: "", allDay: true, location: "", notes: "", tz: "" }, "pune în calendar", NOW);
  ttEq([b.allDay, b.start, b.end], [true, "2026-12-20", "2026-12-21"], "all day");
  const c = agendaFix("event", { title: "X", start: "", end: "", allDay: false, location: "", notes: "", tz: "" }, "pune în calendar", NOW);
  ttHas(c.warn.join(" "), /No date/, "no date warns");
});
tt("reminders fix: typed time for a single task", () => {
  const f = agendaFix("todo", { items: [{ title: "Sun la bancă", due: "", notes: "" }] }, "adaugă în Reminders să sun la bancă mâine la 9", NOW);
  ttEq(f.items[0].due, "2026-12-11T09:00");
});

/* ---------- carduri (Calendar și Reminders false) ---------- */
function card(c) { const t = { ask: "x", answer: "", card: { status: "new", ...c } }; const el = cardEl(t); out.appendChild(el); return { t, el }; }
const field = (el, k) => el.querySelector(`[data-f="${k}"]`);
tt("card: event add with alert, then undo", async () => {
  const { t, el } = card({ kind: "event", title: "Test", start: "2026-12-11T02:30", end: "2026-12-11T03:30", allDay: false, location: "", notes: "", alert: 10, warn: [] });
  await ttCalls();
  el.querySelector("[data-add]").click();
  await ttUntil(() => t.card.status === "added", 3000);
  const add = (await ttCalls()).find(c => c.cmd === "calAdd");
  ttEq([add.title, add.start, add.end, add.alert, add.allDay], ["Test", "2026-12-11T02:30", "2026-12-11T03:30", 10, false]);
  const done = out.lastElementChild; done.querySelector("[data-undo]").click();
  await ttUntil(() => t.card.status === "undone", 3000);
  out.lastElementChild.remove();
});
tt("card: overnight end, wrong order end, all day", async () => {
  let { t, el } = card({ kind: "event", title: "Party", start: "2026-12-12T23:00", end: "2026-12-13T01:00", allDay: false, location: "", notes: "", warn: [] });
  el.querySelector("[data-add]").click(); await ttUntil(() => t.card.status === "added", 3000);
  ttEq(t.card.end, "2026-12-13T01:00", "overnight");
  ({ t, el } = card({ kind: "event", title: "Bad", start: "2026-12-12T10:00", end: "2026-12-12T09:00", allDay: false, location: "", notes: "", warn: [] }));
  el.querySelector("[data-add]").click(); await ttUntil(() => t.card.status === "added", 3000);
  ttEq(t.card.end, "2026-12-12T11:00", "end before start → +1h");
  ({ t, el } = card({ kind: "event", title: "Day", start: "2026-12-12T10:00", end: "2026-12-12T11:00", allDay: false, location: "", notes: "", alert: 10, warn: [] }));
  field(el, "allDay").click(); el.querySelector("[data-add]").click(); await ttUntil(() => t.card.status === "added", 3000);
  ttEq([t.card.allDay, t.card.start, t.card.alert], [true, "2026-12-12", -1], "all day");
});
tt("card: cancel saves nothing", async () => {
  const { t, el } = card({ kind: "event", title: "No", start: "2026-12-12T10:00", end: "2026-12-12T11:00", allDay: false, location: "", notes: "", warn: [] });
  await ttCalls(); el.querySelector("[data-cancel]").click();
  ttEq(t.card.status, "cancelled"); ttOk(!(await ttCalls()).some(c => c.cmd === "calAdd"), "calAdd called");
});
tt("card: reminders — unchecked items stay out, list choice", async () => {
  const { t, el } = card({ kind: "todo", items: [{ title: "A", due: "", on: true }, { title: "B", due: "2026-12-11", on: true }, { title: "C", due: "2026-12-11T09:00", on: true }], warn: [] });
  await ttUntil(() => el.querySelectorAll('[data-f="list"] option').length === 2, 3000);
  el.querySelector('[data-k="1"]').click(); el.querySelector('[data-k="1"]').dispatchEvent(new Event("change"));
  field(el, "list").value = "L2";
  await ttCalls(); el.querySelector("[data-add]").click(); await ttUntil(() => t.card.status === "added", 3000);
  const add = (await ttCalls()).find(c => c.cmd === "todoAdd");
  ttEq([add.items.map(i => i.title), add.list, t.card.where], [["A", "C"], "L2", "Work"]);
});

/* ---------- comenzi de memorie ---------- */
tt("memory: remember, forget, not-a-command", () => {
  MEM.length = 0;
  ttHas(memCommand("ține minte că lucrez ca avocat"), /Saved/);
  ttEq(memCommand("ține minte asta?"), null, "question");
  ttEq(memCommand("uită ce am zis, explică altfel"), null, "forget it");
  ttHas(memCommand("uită că lucrez ca avocat"), /Removed/);
  ttEq(MEM.length, 0);
});
tt("memory: facts only when relevant", () => {
  MEM.length = 0; MEM.push({ t: "Lucrez ca avocat", at: 1 }, { t: "Prefer răspunsuri scurte", at: 2 });
  const a = memBlock("care e capitala Franței");
  ttHas(a, /scurte/, "prefs always"); ttNot(a, /avocat/, "fact leaked");
  ttHas(memBlock("ce job am eu?"), /avocat/, "personal question");
  MEM.length = 0; saveMem();
});

/* ---------- limba și citirea cu voce ---------- */
tt("language detection", () => {
  lastDictation = null;
  ttEq(langOf("Can you please tell me when the Game Awards will be?"), "English");
  ttEq(langOf("ce mai faci azi, cum a fost la muncă"), "Romanian");
  ttEq(langOf("ok"), "");
});
tt("language: an explicit request wins over the message's language", () => {
  lastDictation = null;
  ttEq(askedLang("Explain in English, in two sentences: ce înseamnă cuvântul românesc «dor»?"), "English");
  ttEq(askedLang("răspunde-mi în engleză te rog: ce e dorul?"), "English");
  ttEq(askedLang("In English: ce e dorul?"), "English");
  ttEq(askedLang("explică-mi pe scurt în română what a monad is"), "Romanian");
  ttEq(askedLang("Cum se spune dor în engleză?"), "", "a question about a word is not a request");
  ttEq(askedLang("What is dor in Romanian?"), "");
  ttHas(langRule("Explain in English: ce înseamnă «dor»?"), /in English\./);
  ttHas(langRule("Cum se spune dor în engleză?"), /in Romanian\./);
});
tt("time zones in answers: the app computes the conversion", () => {
  const now = new Date(2026, 11, 10, 22, 0);
  const a = tzNotes("The Game Awards 2026 start on Thursday, December 10, at 7:30 p.m. ET.", now);
  ttHas(a, /02:30/); ttHas(a, /Friday 11 December 2026/); ttHas(a, /\+7 h/); ttNot(a, /if today/);
  ttHas(tzNotes("Kick-off 21:00 CET on 29 May 2027", now), /22:00/);
  const y = tzNotes("The show started on Thursday, December 10, at 7:30 p.m. ET.", new Date(2026, 11, 11, 9, 0));
  ttHas(tzNotes("The Game Awards 2026 start on Thursday, December 10, at 7:30 p.m. ET.", new Date(2026, 11, 11, 1, 0)), /Friday 11 December 2026/, "a year in the name is not the date's year");
  ttHas(tzNotes("Final on December 10, 2027 at 8:00 PM ET", new Date(2026, 11, 11, 1, 0)), /Saturday 11 December 2027/, "explicit year kept");
  ttHas(y, /Thursday 10 December/, "a date from yesterday stays in this year"); ttHas(y, /Friday 11 December 2026 (at )?02:30/);
  ttHas(tzNotes("starts at 4:30 PM PT", now), /02:30.*if today|if today.*02:30/);
  ttEq(tzNotes("5 GMT, 3 apples, ora 19:30 la noi", now), "", "no zone or ambiguous");
  ttEq(tzNotes("20:00 EET", now), "", "the user's own zone");
});
tt("system prompt: Calendar is mentioned only when the user talks about it", () => {
  ttNot(sys(false, "Extrage textul din imagine."), /Calendar/);
  ttHas(sys(false, "Pot sa-mi setez-te frumos in calendar sau alarm in 10 minute?"), /Calendar/);
  ttHas(sys(false, "set an alarm for 7"), /Calendar/);
});
tt("meeting question with Internet on Fast: no web search", async () => {
  ttFresh({ web: 1 }); meet.on = true; meet.t0 = Date.now() - 30000;
  meet.segs = [{ t: 0, who: "me", language: "ro", text: "Propun să lansăm aplicația pe 15 ianuarie." }, { t: 6, who: "them", language: "ro", text: "De acord, am decis." }];
  await ttCalls();
  try { q.value = "ce s-a decis despre lansare?"; await send(); ttOk(!(await ttCalls()).some(c => c.cmd === "search"), "searched the web"); }
  finally { meet.on = false; meet.segs = []; }
}, { timeout: 25 });
tt("read aloud: what is spoken", () => {
  speech.inTable = false;
  const s = speakable("## Titlu\nPrima frază [1].\n- punct unu\n```js\nlet x = 1;\n```\n| a | b |\n|---|---|\n| 1 | 2 |\nVezi https://exemplu.ro acum 🎉", "ro");
  ttHas(s, /Titlu\./); ttHas(s, /Prima frază\./); ttHas(s, /punct unu\./); ttHas(s, /Codul e pe ecran/); ttHas(s, /Tabelul e pe ecran/); ttHas(s, /linkul/);
  ttNot(s, /\[1\]|```|let x|\||🎉|https/);
  ttEq(speechLang("Hello there, how are you doing today?"), "en");
  ttEq(speechLang("Bună, ce mai faci?"), "ro");
});

/* ---------- HTML sigur: răspunsurile modelului nu pot rula cod ---------- */
tt("markdown is safe", () => {
  const h = md('<img src=x onerror="window.__pwn=1"> [click](javascript:window.__pwn=2) **ok**', []);
  const box = document.createElement("div"); box.innerHTML = h;
  ttOk(!box.querySelector("img[onerror]"), "raw img kept"); ttOk(![...box.querySelectorAll("a")].some(a => /^javascript:/i.test(a.getAttribute("href") || "")), "js link");
  ttHas(box.innerHTML, /<strong>ok<\/strong>|<b>ok<\/b>/);
});

/* ---------- confidențialitate: textul ferestrei / ședinței nu pleacă în căutări ---------- */
for (const kind of ["win", "meet"]) tt(`privacy: ${kind} text never goes to web search`, async () => {
  ttFresh({ web: 1 });
  ctx.text = "Parola contului este ZEBRA-7781. Întâlnirea secretă e la Origo."; ctx.from = "Mail"; ctx.kind = kind; ctx.priv = true; paintCtx();
  await ttCalls();
  q.value = "rezumă ce e aici și caută mai multe despre Origo"; await send();
  const calls = await ttCalls();
  ttOk(!calls.some(c => (c.cmd === "search" || c.cmd === "fetchPage") && /ZEBRA|secret|Parola/i.test(JSON.stringify(c))), "leaked into search");
}, { timeout: 25 });
tt("privacy: history questions don't search the web", async () => {
  ttFresh({ web: 1 }); await ttCalls();
  q.value = "ce am discutat ieri despre buget?"; await send();
  ttOk(!(await ttCalls()).some(c => c.cmd === "search"), "searched the web");
}, { timeout: 25 });

/* ---------- istoric (izolat) ---------- */
tt("history: save, list, open at turn, delete", async () => {
  ttFresh();
  turns.push({ ask: "prima", answer: "unu", model: FAST, src: [], imgs: [] }, { ask: "a doua", answer: "doi", model: FAST, src: [], imgs: [] });
  persist(); await ttSleep(300);
  const id = convId;
  const l = await native("histList");
  ttOk(JSON.stringify(l).includes(id), "not listed");
  ttFresh(); await loadConv(id, 1);
  ttEq(turns.length, 2, "loaded"); await ttUntil(() => out.querySelectorAll(".turn")[1]?.classList.contains("hit"), 1500, 30);   // evidențierea ține 1,8 s
  await native("histDelete", { id });
  ttOk(!JSON.stringify(await native("histList")).includes(id), "still listed");
});

/* ---------- server oprit ---------- */
tt("server down: opening the window starts it", async () => {
  await ttCalls(); await window.onShow();
  ttOk((await ttCalls()).some(c => c.cmd === "startBackend"), "startBackend not called");
  clearInterval(poll);
});
tt("server down: clear error, server started, question kept in the box", async () => {
  ttFresh({ web: -1 }); await ttCalls();
  q.value = "salut, ce faci?"; await send();
  ttOk(!busy, "still busy");
  ttHas([...out.querySelectorAll(".err")].map(e => e.textContent).join(" "), /connect|server/i, "no error shown");
  ttEq(q.value, "salut, ce faci?", "question lost");
  ttOk((await ttCalls()).some(c => c.cmd === "startBackend"), "server not started");
  q.value = "";
}, { timeout: 25 });

/* ---------- chip „+ window: …”: click → textul ferestrei se atașează ---------- */
tt("window chip: shown for an app window, click attaches its text", async () => {
  ttFresh(); await ttCalls();
  setWindow("Finder", "Proiecte", 4242);
  const chip = $("ctx").querySelector("[data-page]");
  ttOk(chip && !$("ctx").hidden, "no chip");
  ttHas(chip.textContent, /\+ window: Finder – Proiecte/, "chip label");
  const text = "Factura-Octombrie.pdf  12 KB\nContract-Chirie-2026.docx  30 KB\nbuget_trimestru3.xlsx  8 KB";
  pageLoading = true; paintCtx();
  ttHas($("ctx").querySelector(".chip.pg.loading")?.textContent, /^Reading Finder…$/, "loading state"); ttOk($("ctx").querySelector(".chip.pg .spin"), "no spinner");
  pageLoading = false; paintCtx();
  await ttFake("windowText", { text, how: "ax", title: "Proiecte" });
  $("ctx").querySelector("[data-page]").click();
  await ttUntil(() => ctx.text, 3000, 50);
  ttEq(ctx.text, text, "attached text"); ttEq(ctx.kind, "win", "kind");
  ttHas(ctx.from, /Finder – Proiecte/, "from");
  const c = (await ttCalls()).find(c => c.cmd === "windowText");
  ttEq(c?.pid, 4242, "pid sent to native");
  ttHas($("ctx").textContent, /Finder – Proiecte: “Factura/, "attached chip");
  ttOk(!$("ctx").querySelector("[data-page]"), "offer chip still there");
  ttHas($("ctx").querySelector(".cnote")?.textContent, /✓ Added 89 characters from Finder\. Ask about it/, "confirmation under the chip");
  ttOk($("ctx").querySelector(".chip.fresh"), "attached chip not highlighted");
  await ttFake("windowText", { text: "", why: "harness" });
  ctx.text = ""; ctx.from = ""; ctx.kind = ""; noteCtx(null); setWindow("", "", 0);
});
tt("window chip: unreadable window → clear message, nothing attached", async () => {
  ttFresh();
  for (const [r, re] of [[{ text: "", why: "noaccess" }, /Accessibility/], [{ text: "", why: "screen" }, /Screen/], [{ text: "abc", why: "no window on screen" }, /No Finder window is visible/], [{ text: "abc", why: "" }, /Couldn't read text from Finder/]]) {
    setWindow("Finder", "", 7);
    await ttFake("windowText", r);
    $("ctx").querySelector("[data-page]").click();
    await ttUntil(() => !pageLoading, 3000, 50);
    ttEq(ctx.text, "", "attached anyway");
    ttHas(ctxNote?.msg, re, "message next to the chip"); ttOk($("ctx").querySelector(".cnote.bad"), "message not shown");
  }
  await ttFake("windowText", { text: "", why: "harness" });
  noteCtx(null); setWindow("", "", 0);
  ttOk($("ctx").hidden, "chip without a window");
});

/* ---------- fereastra mare (⌘E) ---------- */
tt("full window: chats on the left, click opens one (highlighted), esc doesn't hide, back to small", async () => {
  ttFresh();
  const id = "fw-" + Date.now();
  await native("histSave", { id, data: JSON.stringify({ id, turns: [{ ask: "Zebra full window test", answer: "ok", model: "qwen-9b" }] }),
    meta: { title: "Zebra full window test", updated: Date.now(), model: "qwen-9b", n: 1, text: "Zebra full window test" } });
  await setFull(true);
  ttOk(document.body.classList.contains("full"), "no full class");
  ttOk($("side").contains($("hist")) && !$("hist").hidden, "chat list not in the sidebar");
  ttOk(!out.hidden && $("empty"), "empty state missing");
  const row = [...document.querySelectorAll("#hlist .hrow")].find(r => r.dataset.id === id);
  ttOk(row, "saved chat not listed");
  row.click();
  await ttUntil(() => convId === id, 3000, 50);
  ttEq($("hlist").querySelector(".hrow.cur")?.dataset.id, id, "current chat not highlighted");
  ttOk(!out.hidden && out.querySelector(".turn"), "chat not shown");
  await ttCalls();
  document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
  ttOk(!(await ttCalls()).some(c => c.cmd === "hide"), "esc hid the big window");
  document.dispatchEvent(new KeyboardEvent("keydown", { key: "n", metaKey: true, bubbles: true }));
  ttOk(!convId && $("empty") && !$("hlist").querySelector(".hrow.cur"), "new chat didn't clear");
  await setFull(false);
  ttOk(!document.body.classList.contains("full") && $("app").contains($("hist")) && $("hist").hidden && !$("empty"), "not back to small");
  await native("histDelete", { id });
});

/* ---------- fișiere atașate (trase în fereastră) ---------- */
for (const [k, name, type] of [["doc_docx", "raport.docx", ""], ["doc_rtf", "raport.rtf", "text/rtf"], ["doc_pdf", "raport.pdf", "application/pdf"], ["doc_txt", "raport.txt", "text/plain"]])
  tt(`files: ${name} → its text is attached`, async () => {
    ttFresh(); await addFile(fxFile(k, name, type));
    ttHas(ctx.text, /48\.500/, "text missing"); ttNot(ctx.text, /\u0000|PK\u0003/, "binary garbage");
    ttFresh();
  });
tt("files: an unknown binary is refused, not attached", async () => {
  ttFresh(); await addFile(fxFile("blob_zip", "arhiva.zip"));
  ttEq(ctx.text, "", "garbage attached");
});

/* ---------- vocea pe limbi, chaturile vechi ---------- */
tt("read aloud: each sentence in its own language", async () => {
  const seg = async (text, lang) => (await native("__segments", { text, lang })).map(s => s.lang).join(",");
  ttEq(await seg("Bună ziua, acesta este un răspuns în română. Mai urmează o frază.", "ro"), "ro");
  ttEq(await seg("This is a normal English answer. It has two sentences.", "en"), "en");
  ttEq(await seg("Uite cum poți să îi scrii:\nThank you for your help, I will call you tomorrow.\nApoi semnezi cu numele tău.", "ro"), "ro,en,ro");
  ttEq(await seg("Here is how you say it in Romanian.\nMulțumesc pentru ajutor, te sun mâine.\nThat is polite and natural.", "en"), "en,ro,en");
  ttEq(await seg("Trebuie sa mergi la magazin si sa cumperi paine pentru maine.", "en"), "ro", "Romanian without diacritics");
  ttEq(await seg("The weather is nice today and we should go outside.", "ro"), "en", "wrong base language");
  ttEq(await seg("OK.\nPerfect.\nGoogle Maps.", "ro"), "ro", "short pieces keep the answer's language");
  ttEq(await seg("Codul e pe ecran.\nTabelul e pe ecran.", "ro"), "ro");
  ttEq(await seg("Deschide aplicația Google Calendar și apasă pe Settings.", "ro"), "ro", "English words inside a Romanian sentence");
  ttEq(await seg("Bonjour, je suis très content de vous voir.", "fr"), "fr");
  const t = "Prima frază este aici. This sentence is written in English.\nGata acum cu textul.";
  ttEq((await native("__segments", { text: t, lang: "ro" })).map(s => s.text).join(""), t, "text lost");
});
tt("old chats: thinking and page text removed, everything the user wrote stays", async () => {
  const old = Date.now() - 20 * 864e5, src = [{ title: "Pagina", url: "https://example.com/a", kind: "web", full: "PAGETEXT ".repeat(50) }];
  const mk = (extra = {}) => ({ ask: "întrebare", answer: "răspuns [1]", content: "simplu", reasoning: "THOUGHTS", src: [], imgs: [], ...extra });
  const turns = [mk({ src, content: withSources("Text (din Notes):\n\"\"\"\nATTACHED\n\"\"\"\n\nCererea mea:\nce zici?", src) }), mk({ src, content: withSources("raport", src, true) }),
                 mk({ content: "ATTACHED2" }), mk({ src: [{ ...src[0], kind: "doc" }], content: withSources("din doc", [{ ...src[0], kind: "doc" }]) })];
  const put = (id, updated, data) => native("histSave", { id, data: data ?? JSON.stringify({ id, turns }), meta: { title: id, updated, n: 4 } });
  await put("slim-old", old); await put("slim-new", Date.now()); await put("slim-bad", old, "{bad PAGETEXT");
  const before = await native("histLoad", { id: "slim-new" }), r = await native("__compact");
  ttEq(r.chats, 1); ttOk(r.saved > 400);
  const c = JSON.parse(await native("histLoad", { id: "slim-old" })).turns;
  ttEq(c[0].content, "Text (din Notes):\n\"\"\"\nATTACHED\n\"\"\"\n\nCererea mea:\nce zici?"); ttEq(c[1].content, "raport"); ttEq(c[2].content, "ATTACHED2");
  ttHas(c[3].content, /PAGETEXT/, "text from the user's document was removed");
  ttEq(c.map(t => t.ask + t.answer + t.reasoning).join(), Array(4).fill("întrebarerăspuns [1]").join()); ttEq(c[0].src[0].url, src[0].url);
  ttEq(await native("histLoad", { id: "slim-new" }), before, "recent chat changed"); ttEq(await native("histLoad", { id: "slim-bad" }), "{bad PAGETEXT");
  ttEq((await native("histList")).find(h => h.id === "slim-old").updated, old, "date changed");
  ttEq((await native("__compact")).chats, 0, "second run");
  await native("histDelete", { ids: ["slim-old", "slim-new", "slim-bad", "index", "../x"] });
  ttOk(!(await native("histList")).some(h => /^slim-/.test(h.id))); ttOk(!(await native("histLoad", { id: "slim-new" })), "file left");
});
tt("saved chats: more than 150 are kept", async () => {
  const ids = Array.from({ length: 160 }, (_, i) => "many-" + i);
  for (const [i, id] of ids.entries()) await native("histSave", { id, data: "{}", meta: { title: id, updated: 1000 + i } });
  try { ttEq((await native("histList")).filter(h => /^many-/.test(h.id)).length, 160); } finally { await native("histDelete", { ids }); }
});
