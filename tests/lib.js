// Mini-framework pentru teste, rulat în pagina aplicației (harness offscreen). Cazurile: tt("zonă: nume", async () => {...}).
// Un caz trece dacă nu aruncă; ttEq / ttOk aruncă cu un mesaj clar. Rezultatele: window.__T.results.
window.__T = { results: [], done: false };
var ttCases = [];
function tt(name, fn, opts = {}) { ttCases.push({ name, fn, ...opts }); }
function ttOk(cond, msg) { if (!cond) throw new Error(msg || "failed"); }
function ttEq(got, want, msg) {
  const g = JSON.stringify(got), w = JSON.stringify(want);
  if (g !== w) throw new Error((msg ? msg + ": " : "") + "got " + g + ", want " + w);
}
function ttHas(str, re, msg) { if (!re.test(String(str))) throw new Error((msg ? msg + ": " : "") + JSON.stringify(String(str).slice(0, 300)) + " !~ " + re); }
function ttNot(str, re, msg) { if (re.test(String(str))) throw new Error((msg ? msg + ": " : "") + JSON.stringify(String(str).slice(0, 300)) + " =~ " + re); }
const ttSleep = ms => new Promise(r => setTimeout(r, ms));
async function ttUntil(fn, ms = 60000, step = 200) { const t0 = Date.now(); while (Date.now() - t0 < ms) { if (await fn()) return true; await ttSleep(step); } throw new Error("timeout"); }
const ttCalls = async (clear = true) => (await native("__calls", { clear })) || [];
// tastă apăsată în pagină (scurtături)
const key = (k, o = {}) => document.dispatchEvent(new KeyboardEvent("keydown", { key: k, code: o.code || (k.length === 1 ? "Key" + k.toUpperCase() : k), bubbles: true, cancelable: true, ...o }));
const ttFake = (name, value) => native("__fake", { name, value });
// conversație nouă, curată, cu setări cunoscute
function ttFresh(over = {}) {
  if (busy && ctrl) ctrl.abort();
  busy = false;
  reset();
  Object.assign(state, { auto: true, web: -1, think: 0 }, over);
  ctx.text = ""; ctx.from = ""; ctx.url = ""; ctx.kind = ""; ctx.priv = false; ctx.images = []; paintCtx();
}
// trimite o întrebare ca din câmpul de scris și întoarce turul nou
async function ttSend(text, opts = {}) {
  const n = turns.length;
  q.value = text;
  await send(undefined, undefined, opts);
  ttOk(turns.length > n, "no new turn");
  return turns.at(-1);
}
async function ttRun(filter) {
  const re = filter ? new RegExp(filter, "i") : null;
  for (const c of ttCases) {
    if (re && !re.test(c.name)) continue;
    const t0 = performance.now();
    try {
      const r = await Promise.race([c.fn(), ttSleep((c.timeout || 30) * 1000).then(() => { throw new Error("case timeout " + (c.timeout || 30) + " s"); })]);
      window.__T.results.push({ name: c.name, ok: true, info: typeof r === "string" ? r.slice(0, 500) : "", ms: Math.round(performance.now() - t0) });
    } catch (e) {
      window.__T.results.push({ name: c.name, ok: false, info: String(e && e.message || e).slice(0, 700), ms: Math.round(performance.now() - t0) });
      if (busy && ctrl) ctrl.abort();
    }
  }
  window.__T.done = true;
}
