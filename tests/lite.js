// Chat Rapid Lite: doar Gemini gratuit. Folosește ajutoarele din ux.js, fără cazurile lui.
ttCases.length = 0;
const LKEY = "TESTLITE-not-real-0000000000000000";
const DDG_HTML = `<div class="result"><a class="result__a" href="https://ads.example/x">x</a></div>`.replace("https://ads.example/x", "https://duckduckgo.com/y.js?ad=1") +
  `<div class="result"><a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fcafea.example%2Fetiopia&rut=1">Cafea Etiopia</a><a class="result__snippet">250 g, 85 lei</a></div>` +
  `<div class="result"><a class="result__a" href="https://prajit.example/">Prajit</a><a class="result__snippet">de la 60 lei</a></div>`;
const cloudBodies = async () => ((await (await fetch(API + "/__state")).json()).cloud || []);
async function liteFresh() {
  await freshAll(); $("cloudbar").hidden = true; page = null; MEM.length = 0;
  await fetch(API + "/__cloudclear", { method: "POST", body: "{}" }); await native("cloudKey", { set: LKEY }); cloudKey = true;
  state.cloud = "gemini-4-hydrogen"; state.think = 0; state.coffee = false; await ttFake("fetchPage", { html: "" }); await native("__calls", { clear: true }); paint();
}
const vis = id => !!$(id) && getComputedStyle($(id)).display !== "none";
ttx("lite: empty window, key bar, shortcuts (all sizes)", async () => {
  await uxMatrix("lite-empty", liteFresh);
  await uxMatrix("lite-key", async () => { await liteFresh(); await native("cloudKey", { set: "" }); await window.onShow(); });
  await uxMatrix("lite-keys", async () => { await liteFresh(); toggleKeys(true); }, { teardown: () => toggleKeys(false) });
  await uxMatrix("lite-coffee", async () => { await liteFresh(); $("coffee").click(); flashMsg = null; paint(); await answered("**18 g → 36 g**, 25–30 s."); });
  await uxMatrix("lite-answer", async () => { await liteFresh(); await answered("Salut! **Gata.**"); });
});
tt("lite: only the free models, nothing that needs a local model", async () => {
  await liteFresh();
  ttEq(Object.keys(CLOUD), ["gemini-4-hydrogen", "gemini-3.8-flash", "gemma-4-31b"]);
  ttEq([...document.querySelectorAll("#model button")].map(b => b.textContent), ["Hydrogen", "Flash", "Gemma"]);
  for (const id of ["deep", "pics", "mic", "meetb", "taskb", "memb"]) ttOk(!vis(id), id + " visible");
  for (const id of ["coffee", "web", "think", "factb", "actb", "histb", "attach"]) ttOk(vis(id), id + " hidden");
  ttNot($("keys").textContent, /9B|27B|dictate|memory|Research|meeting/i);
  key("2", { metaKey: true, code: "Digit2" }); ttEq(state.cloud, "gemini-3.8-flash"); ttOk($("model").children[1].classList.contains("on"));
  for (const k of ["m", "j", "r", "p"]) key(k, { metaKey: true });
  ttOk(!memOpen && !tasksOpen && state.web < 3, "a hidden feature opened");
});
tt("lite: first start asks for the key, saves it, then answers", async () => {
  await liteFresh(); await native("cloudKey", { set: "" });
  await window.onShow(); ttOk(!$("cloudbar").hidden && $("ckey"), "no key bar"); ttNot($("cloudbar").textContent, /primary|secondary/i);
  $("ckey").value = LKEY; $("ckey").dispatchEvent(new Event("input")); $("cloudbar").querySelector("[data-save]").click();
  await ttUntil(() => cloudKey && $("cloudbar").hidden, 3000, 50); ttEq(state.cloud, "gemini-4-hydrogen");
  await fakeLLM({ answer: "Salut." }); const t = await ttSend("salut"); ttHas(t.answer, /Salut/); ttNot(t.meta, /\$|pricing/);
  ttNot(document.documentElement.outerHTML + JSON.stringify(localStorage), /TESTLITE/, "key left in the page");
  window.editKey(); $("cloudbar").querySelector("[data-del]").click(); await ttUntil(() => !cloudKey, 2000, 50);
  ttEq(state.cloud, "gemini-4-hydrogen"); ttEq(await native("cloudKey"), false);
});
tt("lite: each model goes out with its real id, one request per question", async () => {
  for (const [id, api] of [["gemini-4-hydrogen", "gemini-4-hydrogen"], ["gemini-3.8-flash", "gemini-3.8-flash"], ["gemma-4-31b", "gemma-4-31b-it"]]) {
    await liteFresh(); setCloud(id); await fakeLLM({ answer: "Ok." }); await ttSend("Care e diferența dintre un râu și un fluviu?");
    const c = await cloudBodies(); ttEq(c.length, 1, id); ttEq([c[0].body.model, c[0].auth], [api, "Bearer " + LKEY]);
  }
});
tt("lite: web search uses DuckDuckGo directly, one Gemini request", async () => {
  await liteFresh(); state.web = -1; await ttFake("fetchPage", { html: DDG_HTML }); await fakeLLM({ answer: "Etiopia [1]." });
  const t = await ttSend("cauta-mi cafea de specialitate pana in 150 de lei");
  ttEq(t.src.map(s => s.url), ["https://cafea.example/etiopia", "https://prajit.example/"]);
  const calls = await ttCalls(), u = calls.filter(c => c.cmd === "fetchPage").map(c => decodeURIComponent(c.url));
  ttEq(u[0], "https://html.duckduckgo.com/html/?q=cafea de specialitate pana in 150 de lei");
  const c = await cloudBodies(); ttEq(c.length, 1); ttHas(JSON.stringify(c[0].body.messages), /85 lei/);
});
tt("lite: Bing is the backup and its links are decoded", async () => {
  await liteFresh();
  await ttFake("fetchPage", { html: `<li class="b_algo"><h2><a href="https://www.bing.com/ck/a?u=a1${btoa("https://exemplu.example/a").replace(/=+$/, "")}&ntb=1">Rețetă sarmale</a></h2><div class="b_caption"><p>text</p></div></li>` +
    `<li class="b_algo"><h2><a href="https://alt.example/">Excel help</a></h2><div class="b_caption"><p>columns</p></div></li>` });
  ttEq(await webSearch("reteta sarmale"), [{ title: "Rețetă sarmale", url: "https://exemplu.example/a", content: "text" }]);
  await ttFake("fetchPage", { error: "offline" }); ttEq(await webSearch("x"), []);
});
tt("lite: window text goes only when attached with its button", async () => {
  await liteFresh(); setWindow("Mail", "Inbox", 4242); await ttFake("windowText", { text: "TEXTSINTETIC de probă, destul de lung ca să fie citit din fereastră." });
  await fakeLLM({ answer: "Ok." }); await ttSend("ce zice mesajul ăsta?");
  ttNot(JSON.stringify(await cloudBodies()), /TEXTSINTETIC/, "read without the button"); ttOk(!(await ttCalls()).some(c => c.cmd === "windowText"), "window read");
  $("ctx").querySelector("[data-page]").click(); await ttUntil(() => !!ctx.text, 3000, 50); state.web = -1; const t = await ttSend("rezumă azi");
  ttHas(JSON.stringify((await cloudBodies()).at(-1).body.messages), /TEXTSINTETIC/); ttEq(t.src.length, 0);
  ttOk(!(await ttCalls()).some(c => /TEXTSINTETIC/.test(c.url || "")), "window text in a web search");
});
tt("lite: memory, saved chats, agenda are never used", async () => {
  await liteFresh(); MEM.push({ t: "Numele meu e Zamfir Testescu", at: 1 });
  try {
    await fakeLLM({ answer: "Ok." });
    for (const s of ["cum mă numesc?", "ce am discutat ieri despre buget?", "pune în calendar dentist mâine la 10", "ține minte că îmi place ceaiul", "amintește-mi peste 20 de minute să sun"]) { reset(); await ttSend(s); }
    const c = await cloudBodies(); ttEq(c.length, 5); ttOk(c.every(x => /cannot set reminders/.test(x.body.messages[0].content)), "the limits are missing"); ttNot(JSON.stringify(c), /Zamfir|Chat Rapid\)/);
    const cmds = (await ttCalls()).map(x => x.cmd); for (const b of ["histSemantic", "calAdd", "todoAdd", "startBackend", "micStart", "meetStart"]) ttOk(!cmds.includes(b), b);
  } finally { MEM.length = 0; saveMem(); }
});
tt("lite: errors are clear, Try again stays on Gemini", async () => {
  for (const [status, re] of [[429, /free limit.*⌘1–3/], [404, /error 404.*⌘1–3/], [503, /error 503/], [401, /refused the API key.*menu/]]) {
    await liteFresh(); await fakeLLM({ status, error: "x" }); q.value = "salut"; await send(); ttHas(out.textContent, re); ttNot(out.textContent, /local model|primary|secondary/);
    ttEq((await cloudBodies()).length, 1, "resent by itself");
  }
  await fakeLLM({ answer: "Merge." }); out.querySelector(".retry").click(); await ttUntil(() => /Merge/.test(turns.at(-1)?.answer || ""), 5000, 50);
  ttNot(out.textContent, /Redo with/);
});
tt("lite: coffee mode swaps the prompt, is remembered, and turns off", async () => {
  await liteFresh(); const sysOf = async () => (await cloudBodies()).at(-1).body.messages[0].content;
  key("b", { metaKey: true }); ttOk(state.coffee && $("coffee").classList.contains("on")); ttEq(q.placeholder, "Ask about coffee…"); ttOk(JSON.parse(localStorage.getItem("qc")).coffee, "not saved");
  await fakeLLM({ answer: "Ok." }); let t = await ttSend("care e capitala Franței?"); ttHas(t.meta, /coffee/);
  ttHas(await sysOf(), /Scope: coffee only/); ttHas(await sysOf(), /cannot set reminders/); ttNot(await sysOf(), /orice întrebare/);
  ttHas(JSON.stringify((await cloudBodies()).at(-1).body.messages.at(-1)), /coffee mode is on/); ttNot(JSON.stringify(t.content), /coffee mode is on/, "note saved in the chat");
  $("coffee").click(); await ttSend("salut"); ttNot(await sysOf(), /coffee only/); ttHas(await sysOf(), /orice întrebare/); ttEq(q.placeholder, "Ask anything…");
});
tt("lite: coffee mode searches the web only for coffee", async () => {
  await liteFresh(); state.coffee = true; state.web = -1; await ttFake("fetchPage", { html: DDG_HTML }); await fakeLLM({ answer: "Ok." });
  let t = await ttSend("cum e vremea mâine la mare?"); ttEq(t.src.length, 0, "searched for something else");
  t = await ttSend("cât costă o cafea de specialitate azi?"); ttEq(t.src.length, 2);
  reset(); ttEq(liteQuery("cele mai bune modele sub 500 de lei"), "cafea cele mai bune modele sub 500 de lei"); ttEq(liteQuery("latest V60 recipe from a champion"), "latest V60 recipe from a champion");
  state.coffee = false; ttEq(liteQuery("cele mai bune modele sub 500 de lei"), "cele mai bune modele sub 500 de lei");
});
tt("lite: a failed request keeps what was attached, for questions and for actions", async () => {
  for (const act of [false, true]) {
    await liteFresh(); setContext("DOCSINTETIC: contractul expiră pe 5 mai.", "contract.pdf"); await fakeLLM({ status: 429, error: "x" });
    if (act) await send("Rezumă textul.", "Summarize"); else { q.value = "când expiră?"; await send(); }
    const b = out.querySelector(".retry"); ttOk(b, "no Try again"); await fakeLLM({ answer: "Pe 5 mai." }); b.click();
    await ttUntil(() => turns.at(-1)?.answer === "Pe 5 mai.", 5000, 50);
    const c = await cloudBodies(); ttEq(c.length, 2); ttHas(JSON.stringify(c[1].body.messages.at(-1)), /DOCSINTETIC/); ttOk(!out.querySelector(".err"), "old error still shown");
  }
});
tt("lite: only real follow-ups are searched together with the question before", async () => {
  await liteFresh(); turns.push({ ask: "care e capitala Australiei?", answer: "Canberra", src: [], imgs: [] });
  ttEq(liteQuery("vremea Cluj azi"), "vremea Cluj azi"); ttHas(liteQuery("dar în Cluj?"), /Australiei/); ttHas(liteQuery("și azi?"), /Australiei/);
  turns.length = 0;
});
