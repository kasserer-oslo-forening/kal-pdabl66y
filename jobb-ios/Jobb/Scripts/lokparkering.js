// ==UserScript==
// @name         Lokparkering mobil
// @description  Mobilvisning av lokparkeringen (alnabru.cnlok.org): lokene per spor som en ren liste
// @version      0.1.0
// @match        https://alnabru.cnlok.org/*
// @match        https://*.cnlok.org/*
// @run-at       document-idle
// @inject-into  content
// @noframes
// ==/UserScript==

// Leser bare det siden selv viser (kortene og sporene). Henter ingen data selv og endrer ingenting.
// For å flytte lok: trykk «Original» og bruk siden som vanlig.

(function () {
  'use strict';
  if (window.__lokMobil) return;
  window.__lokMobil = true;
  const OFF_KEY = 'lok-mobil-av';
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

  const CSS = `
  :host { all: initial; }
  * { box-sizing: border-box; }
  .app { --bg:#f3f5f6; --surf:#fff; --surf2:#e7ebee; --line:#d5dbe0; --tx:#121a20; --mut:#4f5d68; --dim:#71808b;
    position: fixed; inset: 0; z-index: 2147483000; background: var(--bg); color: var(--tx); display: flex; flex-direction: column;
    font: 400 15px/1.3 -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif; padding-top: env(safe-area-inset-top); }
  @media (prefers-color-scheme: dark) { .app { --bg:#111417; --surf:#1b2025; --surf2:#232a30; --line:#2c343b; --tx:#e8edf1; --mut:#a5b1ba; --dim:#7c8994; } }
  button { font: inherit; color: inherit; background: none; border: 0; cursor: pointer; }
  .top { display: flex; align-items: center; gap: 8px; padding: 10px 12px 8px; border-bottom: 1px solid var(--line); flex-wrap: wrap; }
  .top h1 { margin: 0; font-size: 19px; font-weight: 700; flex: 1; }
  .seg { display: flex; background: var(--surf2); border-radius: 10px; padding: 3px; gap: 3px; }
  .seg button { height: 34px; padding: 0 12px; border-radius: 8px; font-size: 14px; color: var(--mut); }
  .seg button.on { background: var(--tx); color: var(--bg); font-weight: 700; }
  .btn { height: 36px; padding: 0 12px; border-radius: 10px; background: var(--surf2); font-size: 14px; }
  .info { font-size: 12px; color: var(--dim); padding: 6px 14px 0; }
  .main { flex: 1; overflow-y: auto; -webkit-overflow-scrolling: touch; padding: 6px 12px 24px; }
  .sec { display: flex; align-items: baseline; gap: 8px; margin: 14px 2px 6px; }
  .sec b { font-size: 17px; }
  .sec span { font-size: 12px; color: var(--dim); }
  /* 5–6 lok per spor: tre i bredden, nummer i rekkefølge fra venstre */
  .cards { display: grid; grid-template-columns: repeat(auto-fill, minmax(104px, 1fr)); gap: 5px; }
  .card { border-radius: 10px; padding: 6px 8px; color: #fff; min-height: 52px; position: relative; overflow: hidden; }
  .card .pos { position: absolute; top: 4px; right: 6px; font-size: 11px; font-weight: 800; opacity: .75; }
  .card .no { font-size: 18px; font-weight: 800; letter-spacing: .01em; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; padding-right: 14px; }
  .card .l { font-size: 13px; opacity: .92; }
  .card .flag { font-size: 11px; font-weight: 700; text-transform: uppercase; opacity: .85; }
  .empty { color: var(--dim); font-size: 14px; padding: 4px 2px; }
  `;

  let host, root, mainEl, infoEl;

  // Finn spor/grupper ut fra overskriftene siden viser (R52, R53 …, Tømmer, Sarpsborg, Fuel)
  // For appen Jobb: hvor står lokene? [{ spor, lok: ['16-2202', …] }] (venstre → høyre)
  // Hvert kort har også toget loket er satt opp til, f.eks. «5811-20:36» / «SØNDAG».
  window.__jobbLokBoard = async () => {
    // vent til siden har tegnet kortene (opptil 15 s)
    for (let i = 0; i < 30; i++) {
      const gs = readBoard();
      if (gs && gs.some((g) => g.cards.length)) {
        return gs.map((g) => ({ spor: g.name, ute: g.name === 'Ikke kommet ennå', kort: g.cards.map((c) => ({ lok: c.no, info: c.rest || [], planlagt: c.flag ? c.flag.replace(/^planlagt /, '') : '', ute: !!c.flag || g.name === 'Ikke kommet ennå' })) }));
      }
      await new Promise((r) => setTimeout(r, 500));
    }
    return null;
  };

  function readBoard() {
    const labels = [...document.querySelectorAll('main span, main div, main p, main h2, main h3')]
      .filter((e) => e.children.length === 0 && /^(R\d{2,3}|[A-ZÆØÅ][a-zæøåA-ZÆØÅ ]{2,20})$/.test(e.textContent.trim()))
      .filter((e) => !e.closest('button'));
    const cardsBox = document.querySelector('main div.absolute.inset-0');
    if (!cardsBox) return null;
    const groups = [];
    const realLabels = labels.filter((l) => !cardsBox.contains(l) && !l.closest('.sr-only'));
    for (const l of realLabels) {
      const name = l.textContent.trim();
      // største omsluttende blokk som ikke også inneholder et annet spor/gruppe
      let block = null;
      for (let e = l.parentElement, i = 0; e && i < 4; e = e.parentElement, i++) {
        if (e.contains(cardsBox)) break;
        if (realLabels.some((o) => o !== l && o.textContent.trim() !== name && e.contains(o))) break;
        block = e;
      }
      if (!block) continue;
      const r = block.getBoundingClientRect();
      if (r.width < 60 || r.height < 30) continue;
      if (groups.some((g) => g.name === name && Math.abs(g.r.top - r.top) < 4)) continue;
      groups.push({ name, r, cards: [], track: /^R\d/.test(name) });
    }
    // dobbeltoppføringer med samme navn (f.eks. «Fuel» to steder): behold den største
    const byName = {};
    groups.forEach((g) => { if (!byName[g.name] || g.r.width * g.r.height > byName[g.name].r.width * byName[g.name].r.height) byName[g.name] = g; });
    const gs = Object.values(byName).sort((a, b) => a.r.top - b.r.top || a.r.left - b.r.left);
    // Kort til høyre for sporene er lok som er planlagt parkert der, men som ikke har kommet ennå
    const outside = { name: 'Ikke kommet ennå', r: null, cards: [], track: false };

    for (const c of cardsBox.children) {
      const r = c.getBoundingClientRect();
      if (!r.width) continue;
      const cx = r.left + r.width / 2, cy = r.top + r.height / 2;
      const lines = c.innerText.split('\n').map((s) => s.trim()).filter(Boolean);
      if (!lines.length) continue;
      // fargen kortet har på siden (status)
      let bg = '';
      for (const e of [c, ...c.querySelectorAll('*')]) { const b = getComputedStyle(e).backgroundColor; if (b && b !== 'rgba(0, 0, 0, 0)' && b !== 'transparent') { bg = b; break; } }
      const card = { no: lines[0], rest: lines.slice(1), bg, x: cx };
      let g = gs.find((g) => cx >= g.r.left && cx <= g.r.right && cy >= g.r.top && cy <= g.r.bottom);
      if (!g) {
        // til høyre for et spor: regn det som utenfor, men ved det sporet
        const row = gs.find((g) => g.track && cy >= g.r.top && cy <= g.r.bottom);
        if (row) { card.flag = 'planlagt ' + row.name; outside.cards.push(card); continue; }
        // ellers nærmeste gruppe
        g = gs.slice().sort((a, b) => Math.hypot(cx - (a.r.left + a.r.width / 2), cy - (a.r.top + a.r.height / 2)) - Math.hypot(cx - (b.r.left + b.r.width / 2), cy - (b.r.top + b.r.height / 2)))[0];
      }
      if (g) g.cards.push(card); else outside.cards.push(card);
    }
    gs.forEach((g) => g.cards.sort((a, b) => a.x - b.x));
    if (outside.cards.length) gs.splice(gs.filter((g) => g.track).length, 0, outside);
    return gs;
  }

  function pageButtons() {
    return [...document.querySelectorAll('main button')].map((b) => ({ el: b, t: b.innerText.trim().replace(/\s+/g, ' ') })).filter((b) => b.t);
  }

  function render() {
    if (!root) return;
    const btns = pageButtons();
    const places = btns.filter((b) => /^(Alnabru|Lodalen|[A-ZÆØÅ][a-zæøå]+)$/.test(b.t) && !/^Oppdater/i.test(b.t));
    const upd = btns.find((b) => /^Oppdatert/i.test(b.t));
    // valgt sted: knappen med sterkest skrift/understrek
    const active = places.find((b) => /border-b|text-primary|font-semibold|active/.test(b.el.className)) || places[0];
    root.querySelector('.seg').innerHTML = places.map((b, i) => `<button data-place="${i}" class="${b === active ? 'on' : ''}">${esc(b.t)}</button>`).join('');
    root.querySelector('h1').textContent = 'Lokparkering';
    infoEl.textContent = upd ? upd.t : '';
    const gs = readBoard();
    if (!gs) { mainEl.innerHTML = '<div class="empty">Venter på siden …</div>'; return; }
    mainEl.innerHTML = gs.map((g) => `<div class="sec"><b>${esc(g.name)}</b><span>${g.cards.length ? g.cards.length + ' lok' + (g.track ? ' · venstre → høyre' : '') : ''}</span></div>` +
      (g.cards.length ? `<div class="cards">${g.cards.map((c, i) => `<div class="card" style="background:${esc(c.bg || '#3a4148')}">${g.track && g.cards.length > 1 ? `<span class="pos">${i + 1}</span>` : ''}${c.flag ? `<div class="flag">${esc(c.flag)}</div>` : ''}<div class="no">${esc(c.no)}</div>${c.rest.map((l) => `<div class="l">${esc(l)}</div>`).join('')}</div>`).join('')}</div>` : '<div class="empty">Tomt</div>')).join('');
  }

  function mount() {
    host = document.createElement('div');
    root = host.attachShadow({ mode: 'open' });
    root.innerHTML = `<style>${CSS}</style><div class="app"><div class="top"><h1>Lokparkering</h1><div class="seg"></div><button class="btn" data-act="upd">Oppdater</button><button class="btn" data-act="orig">Original</button></div><div class="info"></div><div class="main"></div></div>`;
    document.documentElement.appendChild(host);
    mainEl = root.querySelector('.main');
    infoEl = root.querySelector('.info');
    root.addEventListener('click', (e) => {
      const p = e.target.closest('[data-place]');
      if (p) { const pl = pageButtons().filter((b) => /^(Alnabru|Lodalen|[A-ZÆØÅ][a-zæøå]+)$/.test(b.t) && !/^Oppdater/i.test(b.t))[Number(p.dataset.place)]; if (pl) pl.el.click(); setTimeout(render, 400); return; }
      const a = e.target.closest('[data-act]');
      if (!a) return;
      if (a.dataset.act === 'upd') { const u = pageButtons().find((b) => /^Oppdatert/i.test(b.t)); if (u) u.el.click(); else location.reload(); setTimeout(render, 800); }
      if (a.dataset.act === 'orig') { sessionStorage.setItem(OFF_KEY, '1'); host.remove(); host = null; document.documentElement.style.overflow = ''; showPill(); }
    });
    document.documentElement.style.overflow = 'hidden';
  }

  function showPill() {
    if (document.getElementById('lok-mobil-pill')) return;
    const b = document.createElement('button');
    b.id = 'lok-mobil-pill';
    b.type = 'button';
    b.textContent = 'Mobilvisning';
    b.style.cssText = 'position:fixed;right:12px;bottom:calc(16px + env(safe-area-inset-bottom));z-index:2147483000;height:40px;padding:0 16px;border-radius:20px;border:0;background:#2f6fd6;color:#fff;font:600 14px -apple-system,system-ui,sans-serif;box-shadow:0 2px 8px rgba(0,0,0,.35)';
    b.onclick = () => { sessionStorage.removeItem(OFF_KEY); b.remove(); start(); };
    document.body.appendChild(b);
  }

  let timer, queued = false;
  function start() {
    if (host) return;
    mount();
    render();
    // siden oppdaterer seg selv: tegn på nytt når kortene endres
    new MutationObserver(() => { if (queued || !host) return; queued = true; setTimeout(() => { queued = false; render(); }, 300); })
      .observe(document.querySelector('main') || document.body, { childList: true, subtree: true, characterData: true });
    clearInterval(timer);
    timer = setInterval(() => { if (host && document.visibilityState === 'visible') render(); }, 15000);
  }

  // Siden tegnes med JavaScript: vent til sporene finnes
  let tries = 0;
  const wait = setInterval(() => {
    tries++;
    if (sessionStorage.getItem(OFF_KEY) === '1') { clearInterval(wait); showPill(); return; }
    if (document.querySelector('main div.absolute.inset-0') || tries > 40) { clearInterval(wait); start(); }
  }, 250);
})();
