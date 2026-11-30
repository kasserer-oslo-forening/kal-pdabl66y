// ==UserScript==
// @name         GTPS mobil
// @description  Mobilvisning av GTPS: fullskjermkart uten automatisk utzooming, og søkbar lokvelger i stedet for treet.
// @version      0.1.0
// @match        https://gtps2.cargonet.no/main.page*
// @inject-into  page
// @run-at       document-idle
// @noframes
// ==/UserScript==

(function () {
  'use strict';
  const OFF_KEY = 'gtps-mobil-av';
  const RECENT_KEY = 'gtps-mobil-sist';
  const esc = (s) => String(s == null ? '' : s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);

  // ---------- 1. Stopp automatisk utzooming ----------
  // Siden kaller map.fitBounds(alle lok) ved hver oppdatering (hvert 30. sek) så lenge
  // den globale variabelen userInteracting er false. Vi lar første tilpasning skje,
  // og slår den så av – kartet blir stående der du har lagt det.
  function stopAutoZoom() {
    if (typeof window.newVehicleActivities !== 'function' || window.newVehicleActivities.__gm) return;
    const orig = window.newVehicleActivities;
    const wrapped = function () {
      const r = orig.apply(this, arguments);
      window.userInteracting = true;
      // Første oppdatering på ett lok: sentrer på loket med regionzoom (sidens egen er for nær)
      if (!wrapped.vist && !isAll()) { wrapped.vist = true; setTimeout(showLok, 50); }
      return r;
    };
    wrapped.__gm = true;
    window.newVehicleActivities = wrapped;
    // Har første henting allerede skjedd, er kartet tilpasset – lås det nå.
    if (window.lastPollTime && +window.lastPollTime > 0) window.userInteracting = true;
  }

  const FRESH = 24 * 3600 * 1000; // posisjoner eldre enn et døgn regnes som utdaterte
  const fresh = (v) => v.ts && Date.now() - v.ts < FRESH;

  // Tilpass kartet: på «Alle lok» bare til lok med fersk posisjon (ellers zoomer
  // det ut til hele Europa pga. gamle posisjoner); på ett lok til siden sitt utsnitt.
  async function fitAll() {
    const m = window.map;
    if (!m) return;
    if (isAll()) {
      if (!vehicles) await loadVehicles();
      const pts = (vehicles || []).filter((v) => fresh(v) && v.lat && v.lng);
      if (pts.length) {
        const b = new google.maps.LatLngBounds();
        pts.forEach((v) => b.extend(new google.maps.LatLng(v.lat, v.lng)));
        m.fitBounds(b, 30);
        return;
      }
    }
    if (!isAll()) return showLok();
    if (window.bounds) m.fitBounds(window.bounds);
  }

  // Vis loket midt i kartet med zoom som viser hele regionen (som Egersund–Flekkefjord),
  // så du ser omtrent hvor det er. Kalles også av appen hver gang du åpner GTPS-fanen,
  // slik at kartet viser hvor loket er nå – ikke der det var sist fanen var åpen.
  const REGION_ZOOM = 9;
  async function showLok() {
    const m = window.map;
    if (!m || !window.google || isAll() || !curId) return;
    await loadVehicles();
    const v = (vehicles || []).find((x) => x.id === curId);
    if (!v || !v.lat || !v.lng) return;
    window.userInteracting = true;
    m.setCenter(new google.maps.LatLng(v.lat, v.lng));
    m.setZoom(REGION_ZOOM);
    if (typeof renderList === 'function') renderList();
  }
  window.__jobbVisLok = showLok;

  function setupMap() {
    const m = window.map;
    if (!m || !window.google || !google.maps) return false;
    m.setOptions({ gestureHandling: 'greedy', fullscreenControl: false, streetViewControl: false, mapTypeControl: false });
    return true;
  }

  // ---------- 2. Mobilskall ----------
  const css = `
  @media (max-width: 900px) {
    html.gm-on body { overflow: hidden; }
    html.gm-on nav.navbar, html.gm-on .sidebar, html.gm-on #footer, html.gm-on .mapView > h1 { display: none !important; }
    html.gm-on #googleMap { position: fixed !important; left: 0; right: 0; top: calc(52px + env(safe-area-inset-top)); bottom: 0; width: auto !important; height: auto !important; z-index: 1; }
  }
  #gm-bar, #gm-sheet, #gm-on { display: none; }
  @media (max-width: 900px) {
    html.gm-on #gm-bar { display: flex; }
    html:not(.gm-on) #gm-on { display: block; }
  }
  #gm-bar { position: fixed; left: 0; right: 0; top: 0; z-index: 1000; height: calc(52px + env(safe-area-inset-top)); padding: env(safe-area-inset-top) 8px 0; align-items: center; gap: 6px;
    background: #3d3d3d; color: #fff; font: 15px/1.2 -apple-system, system-ui, sans-serif; box-sizing: border-box; }
  #gm-bar .ttl { flex: 1; min-width: 0; font-weight: 700; font-size: 17px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  #gm-bar button { height: 38px; padding: 0 12px; border: 0; border-radius: 10px; background: #f5a623; color: #222; font: 600 15px -apple-system, system-ui, sans-serif; }
  #gm-bar button.sec { background: #555; color: #fff; padding: 0 10px; }
  #gm-on { position: fixed; right: 10px; bottom: calc(10px + env(safe-area-inset-bottom)); z-index: 1000; height: 36px; padding: 0 14px; border: 0; border-radius: 18px; background: #f5a623; color: #222; font: 600 14px -apple-system, system-ui, sans-serif; }
  #gm-sheet { position: fixed; inset: 0; z-index: 1001; background: #f4f4f4; color: #222; flex-direction: column; font: 15px/1.25 -apple-system, system-ui, sans-serif; }
  #gm-sheet.open { display: flex; }
  #gm-sheet .top { display: flex; gap: 8px; align-items: center; padding: calc(8px + env(safe-area-inset-top)) 10px 8px; background: #3d3d3d; }
  #gm-sheet input { flex: 1; height: 40px; border: 0; border-radius: 10px; padding: 0 12px; font-size: 17px; background: #fff; color: #222; }
  #gm-sheet .top button { height: 40px; padding: 0 12px; border: 0; border-radius: 10px; background: #555; color: #fff; font: 600 15px -apple-system, system-ui, sans-serif; }
  #gm-sheet .list { flex: 1; overflow-y: auto; -webkit-overflow-scrolling: touch; padding: 4px 8px calc(16px + env(safe-area-inset-bottom)); }
  #gm-sheet h3 { margin: 12px 4px 4px; font-size: 12px; font-weight: 700; text-transform: uppercase; letter-spacing: .05em; color: #777; }
  #gm-sheet a.lok { display: flex; align-items: center; gap: 10px; min-height: 50px; padding: 6px 10px; margin: 2px 0; border-radius: 10px; background: #fff; color: #222; text-decoration: none; }
  #gm-sheet a.lok.old { opacity: .5; }
  #gm-sheet a.lok.cur { outline: 2px solid #f5a623; }
  #gm-sheet .nm { width: 86px; flex-shrink: 0; font-weight: 700; font-size: 16px; font-variant-numeric: tabular-nums; }
  #gm-sheet .mid { flex: 1; min-width: 0; display: flex; flex-direction: column; }
  #gm-sheet .mid b, #gm-sheet .mid span { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  #gm-sheet .mid b { font-size: 14px; } #gm-sheet .mid span { font-size: 12px; color: #777; }
  #gm-sheet .rt { flex-shrink: 0; text-align: right; display: flex; flex-direction: column; font-size: 12px; color: #777; }
  #gm-sheet .rt b { font-size: 14px; }
  #gm-sheet .late { color: #b45309; } #gm-sheet .early { color: #15803d; }
  #gm-sheet .empty { padding: 30px 10px; text-align: center; color: #777; }
  @media (prefers-color-scheme: dark) {
    #gm-sheet { background: #111; color: #eee; }
    #gm-sheet a.lok { background: #1e1e1e; color: #eee; }
    #gm-sheet .mid span, #gm-sheet .rt, #gm-sheet h3 { color: #999; }
    #gm-sheet .late { color: #f2a65a; } #gm-sheet .early { color: #6ee7a0; }
  }`;

  let vehicles = null, loadErr = '';
  const curId = new URLSearchParams(location.search).get('currentLocationId');

  const isAll = () => curId === '1' || title() === 'Alle lok';

  function title() {
    const h = document.querySelector('.mapView > h1');
    return h ? h.textContent.trim() : 'GTPS';
  }

  function recent() { try { return JSON.parse(localStorage.getItem(RECENT_KEY) || '[]'); } catch (e) { return []; } }
  function remember(id) {
    try { localStorage.setItem(RECENT_KEY, JSON.stringify([String(id), ...recent().filter((x) => x !== String(id))].slice(0, 6))); } catch (e) { /* ikke viktig */ }
  }

  async function loadVehicles() {
    loadErr = '';
    try {
      const r = await fetch('/vehicle_positions/1?after=' + encodeURIComponent(new Date(0).toISOString()) + '&_=' + Date.now(), { credentials: 'same-origin' });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      const j = await r.json();
      vehicles = (j || []).map((v) => {
        const s = v.vehicleStatus || {};
        return {
          id: String(v.locationId), name: v.locationName || s.vehicleName || '', train: v.subLocationName || '',
          next: s.nextStation || '', last: s.lastStation || '', at: s.atStation || '',
          delay: s.delayInMin, speed: s.speed, ts: s.timestamp, lat: s.lat, lng: s.lng,
        };
      }).sort((a, b) => a.name.localeCompare(b.name, 'nb', { numeric: true }));
    } catch (e) { loadErr = 'Klarte ikke hente lok-listen (' + e.message + '). Er du innlogget?'; }
  }

  const ago = (ts) => {
    if (!ts) return '';
    const m = Math.round((Date.now() - ts) / 60000);
    return m < 1 ? 'nå' : m < 60 ? m + ' min' : m < 1440 ? Math.round(m / 60) + ' t' : Math.round(m / 1440) + ' d';
  };
  const series = (n) => { const m = /^([A-Za-z]*\d+)[-\s]/.exec(n); return m ? m[1] : 'Annet'; };

  function row(v) {
    const where = v.at ? 'På ' + v.at : v.next ? (v.last ? v.last + ' → ' : '→ ') + v.next : '';
    const dl = v.delay == null ? '' : v.delay > 0 ? `<b class="late">+${v.delay}</b>` : v.delay < 0 ? `<b class="early">${v.delay}</b>` : '<b>0</b>';
    const mov = v.speed > 2 ? Math.round(v.speed) + ' km/t' : 'står';
    return `<a class="lok${v.id === curId ? ' cur' : ''}${fresh(v) ? '' : ' old'}" href="/main.page?currentLocationId=${encodeURIComponent(v.id)}" data-id="${esc(v.id)}">
      <span class="nm">${esc(v.name)}</span>
      <span class="mid"><b>${v.train ? 'Tog ' + esc(v.train) : '<span style="font-weight:400">Ikke i tog</span>'}</b><span>${esc(where) || '&nbsp;'}</span></span>
      <span class="rt">${dl || `<b>&nbsp;</b>`}<span>${mov} · ${ago(v.ts)}</span></span></a>`;
  }

  function renderList() {
    const list = sheet.querySelector('.list');
    if (loadErr) { list.innerHTML = `<div class="empty">${esc(loadErr)}</div>`; return; }
    if (!vehicles) { list.innerHTML = '<div class="empty">Henter lok …</div>'; return; }
    const q = sheet.querySelector('input').value.trim().toLowerCase().replace(/\s+/g, '');
    const hit = (v) => !q || (v.name + ' ' + v.train + ' ' + v.next + ' ' + v.last + ' ' + v.at).toLowerCase().replace(/\s+/g, '').includes(q);
    let h = '';
    if (!q) {
      h += `<a class="lok${curId === '1' ? ' cur' : ''}" href="/main.page?currentLocationId=1" data-id="1"><span class="nm">Alle lok</span><span class="mid"><b>Vis alle på kartet</b><span>${vehicles.filter(fresh).length} lok med posisjon siste døgn</span></span></a>`;
      const rec = recent().map((id) => vehicles.find((v) => v.id === id)).filter(Boolean);
      if (rec.length) h += '<h3>Sist valgt</h3>' + rec.map(row).join('');
      const inTrain = vehicles.filter((v) => v.train && fresh(v));
      if (inTrain.length) h += '<h3>I tog nå</h3>' + inTrain.sort((a, b) => a.train.localeCompare(b.train, 'nb', { numeric: true })).map(row).join('');
      const groups = {};
      for (const v of vehicles) (groups[series(v.name)] = groups[series(v.name)] || []).push(v);
      for (const g of Object.keys(groups).sort((a, b) => a.localeCompare(b, 'nb', { numeric: true }))) h += `<h3>${esc(g)}</h3>` + groups[g].map(row).join('');
    } else {
      const hits = vehicles.filter(hit);
      h = hits.length ? hits.map(row).join('') : '<div class="empty">Ingen lok eller tog passer «' + esc(q) + '».</div>';
    }
    list.innerHTML = h;
  }

  let bar, sheet, onBtn;
  function build() {
    const st = document.createElement('style');
    st.textContent = css;
    document.head.appendChild(st);

    bar = document.createElement('div');
    bar.id = 'gm-bar';
    bar.innerHTML = `<span class="ttl"></span>
      <button class="sec" data-a="fit" aria-label="Vis alle på kartet">⤢</button>
      <button data-a="pick">Velg lok</button>
      <button class="sec" data-a="off" aria-label="Vis original side">✕</button>`;
    document.body.appendChild(bar);

    sheet = document.createElement('div');
    sheet.id = 'gm-sheet';
    sheet.innerHTML = `<div class="top"><input type="search" placeholder="Lok, tognummer eller stasjon" autocomplete="off" autocapitalize="off" spellcheck="false"><button data-a="close">Lukk</button></div><div class="list"></div>`;
    document.body.appendChild(sheet);

    onBtn = document.createElement('button');
    onBtn.id = 'gm-on';
    onBtn.textContent = 'Mobilvisning';
    document.body.appendChild(onBtn);

    bar.addEventListener('click', async (e) => {
      const b = e.target.closest('button'); if (!b) return;
      const a = b.dataset.a;
      if (a === 'fit') fitAll();
      else if (a === 'off') setOn(false);
      else if (a === 'pick') openSheet();
    });
    sheet.addEventListener('click', (e) => {
      const b = e.target.closest('button[data-a="close"]');
      if (b) { sheet.classList.remove('open'); return; }
      const l = e.target.closest('a.lok');
      if (l && l.dataset.id !== '1') remember(l.dataset.id);
    });
    sheet.querySelector('input').addEventListener('input', renderList);
    onBtn.addEventListener('click', () => setOn(true));
    bar.querySelector('.ttl').textContent = title();
  }

  async function openSheet() {
    sheet.classList.add('open');
    const inp = sheet.querySelector('input');
    inp.value = '';
    renderList();
    await loadVehicles();
    renderList();
  }

  function setOn(on) {
    try { on ? sessionStorage.removeItem(OFF_KEY) : sessionStorage.setItem(OFF_KEY, '1'); } catch (e) { /* ok */ }
    document.documentElement.classList.toggle('gm-on', on);
    sheet && sheet.classList.remove('open');
  }

  function start() {
    build();
    let off = false;
    try { off = sessionStorage.getItem(OFF_KEY) === '1'; } catch (e) { /* ok */ }
    setOn(!off);
    // Vent på at kartet er laget av siden selv
    let tries = 0;
    const iv = setInterval(() => {
      tries++;
      if (setupMap()) {
        clearInterval(iv);
        stopAutoZoom();
        if (isAll()) setTimeout(fitAll, 1500);
        else setTimeout(showLok, 2500);
      }
      else if (tries > 60) clearInterval(iv);
    }, 250);
    if (curId && curId !== '1') remember(curId);
  }

  if (document.readyState === 'complete') start();
  else window.addEventListener('load', start);
})();
