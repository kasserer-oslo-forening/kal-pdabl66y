// ==UserScript==
// @name         SharePoint-snarvei (CargoNet)
// @description  Mobilvennlig oversikt over Operativ driftsinformasjon CN: dagens vognopptak for dine tog og enkel mappevisning
// @version      0.4.0
// @match        https://nsbas.sharepoint.com/*
// @run-at       document-idle
// @inject-into  content
// @exclude      https://nsbas.sharepoint.com/*.pdf*
// @exclude      https://nsbas.sharepoint.com/*.PDF*
// @noframes
// ==/UserScript==

// SharePoint har streng sikkerhetsregel (CSP) som stopper skript lagt inn i selve siden,
// derfor kjører dette som innholdsskript (content).
// Bare lesing: lister mapper og filer med SharePoints eget grensesnitt (med din egen innlogging),
// og åpner PDF-ene direkte i Safari. Endrer, laster opp eller sletter aldri noe.

(function () {
  'use strict';
  if (window.__spSnarvei) return;
  // PDF-visning og andre filer: ingen knapp
  if ((document.contentType && document.contentType !== 'text/html') || /\.(pdf|docx?|xlsx?|pptx?)$/i.test(location.pathname)) return;
  window.__spSnarvei = true;

  const SITE = (window.__jobbOppsett || {}).sp || '';
  if (!SITE) return;
  const LIB = 'Delte dokumenter';
  const MINE_KEY = 'sp-snarvei-mine';
  const H = { accept: 'application/json;odata=nometadata' };

  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const q = (s) => String(s).replace(/'/g, "''");
  const pad = (n) => String(n).padStart(2, '0');
  const folderName = (d) => `${pad(d.getDate())}.${pad(d.getMonth() + 1)}.${d.getFullYear()}`;
  const dayText = (d) => { const t = d.toLocaleDateString('nb-NO', { weekday: 'long', day: 'numeric', month: 'long' }); return t.charAt(0).toUpperCase() + t.slice(1); };
  const addDays = (d, n) => { const x = new Date(d); x.setDate(x.getDate() + n); return x; };
  const trainNo = (s) => String(s || '').replace(/\D/g, '');

  async function api(path) {
    const r = await fetch(SITE + '/_api/web/' + path, { headers: H, credentials: 'same-origin' });
    if (!r.ok) throw new Error('SharePoint svarte ' + r.status);
    return (await r.json()).value || [];
  }
  const listFolders = (rel) => api(`GetFolderByServerRelativeUrl('${q(rel)}')/Folders?$select=Name,ItemCount,ServerRelativeUrl,TimeLastModified`);
  const listFiles = (rel) => api(`GetFolderByServerRelativeUrl('${q(rel)}')/Files?$select=Name,ServerRelativeUrl,TimeCreated,TimeLastModified,Length`);

  // Åpne filer: PDF direkte i Safari, Office-filer i nettleserversjonen, sider som de er
  const fileHref = (url, name) => {
    const u = encodeURI(url);
    if (/\.(docx?|xlsx?|pptx?)$/i.test(name || url)) return u + '?web=1';
    return u;
  };
  const SKIP_LIBS = /^(Site Assets|Style Library|Form Templates|Agentressurser|Documents)$/i;
  async function listLibs() {
    const v = await api("lists?$filter=Hidden eq false and BaseTemplate eq 101&$select=Title,ItemCount,RootFolder/ServerRelativeUrl&$expand=RootFolder");
    return v.filter((l) => !SKIP_LIBS.test(l.Title) && l.ItemCount > 0).map((l) => ({ Name: l.Title, ItemCount: l.ItemCount, ServerRelativeUrl: l.RootFolder.ServerRelativeUrl }));
  }
  async function listPages() {
    const lists = await api("lists?$filter=Hidden eq false and BaseTemplate eq 119&$select=RootFolder/ServerRelativeUrl&$expand=RootFolder");
    if (!lists.length) return [];
    const f = await listFiles(lists[0].RootFolder.ServerRelativeUrl);
    return f.map((p) => ({ title: (p.Title || p.Name.replace(/\.aspx$/i, '')).trim(), url: p.ServerRelativeUrl })).filter((p) => p.title && !/^home$/i.test(p.title)).sort((a, b) => a.title.localeCompare(b.title, 'nb'));
  }
  async function searchSite(text) {
    const qt = `${text} path:"${location.origin}${SITE}"`;
    const r = await fetch(`${SITE}/_api/search/query?querytext='${encodeURIComponent(q(qt))}'&selectproperties='Title,Path,FileExtension,LastModifiedTime,IsContainer'&rowlimit=40&trimduplicates=true`, { headers: H, credentials: 'same-origin' });
    if (!r.ok) throw new Error('Søket svarte ' + r.status);
    const j = await r.json();
    const rows = (j.PrimaryQueryResult && j.PrimaryQueryResult.RelevantResults && j.PrimaryQueryResult.RelevantResults.Table.Rows) || [];
    return rows.map((x) => { const o = {}; x.Cells.forEach((c) => (o[c.Key] = c.Value)); return o; })
      .filter((o) => o.Path && o.IsContainer !== 'true')
      .map((o) => ({ title: o.Title || decodeURIComponent(o.Path.split('/').pop()), ext: (o.FileExtension || '').toLowerCase(), url: o.Path.replace(location.origin, ''), mod: o.LastModifiedTime }));
  }

  // «5071 2026-11-28 fra Loenga (Laget 28.11 05.12).pdf»
  function parseVO(name) {
    const m = name.match(/^(\d+)\s+(\d{4}-\d{2}-\d{2})\s+(?:fra|från)\s+(.+?)\s*\((\w+)\s+([\d.]+\s+[\d.]+)\)\.pdf$/i);
    if (!m) return null;
    return { tog: m[1], dato: m[2], fra: m[3], hva: m[4], tid: m[5] };
  }

  // ---------- tilstand ----------
  const hashParams = new URLSearchParams((location.hash || '').replace(/^#/, ''));
  if (hashParams.get('fd-tog')) localStorage.setItem(MINE_KEY, hashParams.get('fd-tog'));
  // Hvor er vi? Mappevisning (…/Forms/AllItems.aspx?id=…), forsiden, eller en side.
  const OFF_KEY = 'sp-snarvei-av';
  const decPath = decodeURIComponent(location.pathname);
  const inSite = decPath.toLowerCase().startsWith(SITE.toLowerCase());
  const isHome = inSite && /^\/sites\/[^/]+\/?(sitepages\/home\.aspx)?$/i.test(decPath);
  let startFolder = null;
  if (inSite && /\/forms\/[^/]+\.aspx$/i.test(decPath)) {
    const id = new URLSearchParams(location.search).get('id');
    startFolder = id ? id.replace(/\/$/, '') : decPath.replace(/\/forms\/[^/]+\.aspx$/i, '');
  }
  const autoOpen = !!hashParams.get('fd-tog') || (inSite && (isHome || startFolder) && sessionStorage.getItem(OFF_KEY) !== '1');

  const S = {
    open: autoOpen,
    view: hashParams.get('fd-tog') ? 'vo' : 'hjem', // hjem | vo | mappe | sider | sok
    day: hashParams.get('dato') ? new Date(hashParams.get('dato') + 'T12:00:00') : new Date(),
    mine: (localStorage.getItem(MINE_KEY) || '').split(/[,\s]+/).map(trainNo).filter(Boolean),
    visAlle: false,
    voRoot: null, roots: null,
    files: null, err: '', loading: false,
    path: [], // mappevisning: [{name, rel}]
    folderData: null,
    libs: null, pages: null, sok: '', sokRes: null,
  };

  // ---------- stil ----------
  const CSS = `
  :host { all: initial; }
  * { box-sizing: border-box; }
  .app { --bg:#f3f5f6; --surf:#fff; --surf2:#e7ebee; --line:#d5dbe0; --tx:#121a20; --mut:#4f5d68; --dim:#71808b; --acc:#c4610f; --acc2:#1f5fbf; --ok:#0a7a52;
    position: fixed; inset: 0; z-index: 2147483000; background: var(--bg); color: var(--tx); display: flex; flex-direction: column;
    font: 400 15px/1.35 -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif; padding-top: env(safe-area-inset-top); }
  @media (prefers-color-scheme: dark) { .app { --bg:#111417; --surf:#1b2025; --surf2:#232a30; --line:#2c343b; --tx:#e8edf1; --mut:#a5b1ba; --dim:#7c8994; --acc:#f0913a; --acc2:#6ea8ff; --ok:#5fd3a2; } }
  button, a { font: inherit; color: inherit; }
  button { background: none; border: 0; padding: 0; cursor: pointer; text-align: left; }
  .top { display: flex; align-items: center; gap: 10px; padding: 10px 12px 8px; border-bottom: 1px solid var(--line); }
  .top h1 { margin: 0; font-size: 19px; font-weight: 700; flex: 1; min-width: 0; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .ib { width: 40px; height: 40px; border-radius: 10px; background: var(--surf2); display: flex; align-items: center; justify-content: center; flex-shrink: 0; text-align: center; }
  .main { flex: 1; overflow-y: auto; -webkit-overflow-scrolling: touch; padding: 10px 12px 24px; }
  .today { display: block; width: 100%; padding: 14px; border-radius: 14px; background: var(--acc); color: #fff; margin-bottom: 8px; }
  .today .l1 { font-size: 13px; opacity: .9; text-transform: uppercase; letter-spacing: .04em; }
  .today .l2 { font-size: 22px; font-weight: 700; }
  .today .l3 { font-size: 14px; opacity: .95; margin-top: 2px; }
  .chips { display: flex; gap: 6px; flex-wrap: wrap; margin: 8px 0; }
  .chip { height: 36px; padding: 0 14px; border-radius: 18px; background: var(--surf2); color: var(--mut); font-size: 14px; display: inline-flex; align-items: center; }
  .chip.on { background: var(--tx); color: var(--bg); font-weight: 700; }
  .sec { font-size: 12px; font-weight: 700; color: var(--dim); text-transform: uppercase; letter-spacing: .05em; margin: 16px 2px 6px; }
  .list { display: flex; flex-direction: column; gap: 4px; }
  .row { display: flex; align-items: center; gap: 12px; width: 100%; min-height: 52px; padding: 8px 12px; border-radius: 12px; background: var(--surf); text-decoration: none; }
  .row .ic { width: 28px; flex-shrink: 0; color: var(--dim); display: flex; justify-content: center; }
  .row .t { flex: 1; min-width: 0; }
  .row .t b { display: block; font-size: 16px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .row .t span { display: block; font-size: 13px; color: var(--mut); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .row .n { font-size: 13px; color: var(--dim); flex-shrink: 0; }
  .vo .tog { font-size: 22px; font-weight: 800; min-width: 64px; font-variant-numeric: tabular-nums; }
  .vo.mine { box-shadow: inset 0 0 0 2px var(--acc); }
  .old { opacity: .6; min-height: 40px; }
  .old .tog { font-size: 16px; }
  .mineBox { display: flex; gap: 6px; align-items: center; margin: 6px 0; }
  .mineBox input { flex: 1; min-width: 0; height: 40px; padding: 0 12px; border-radius: 10px; border: 1px solid var(--line); background: var(--surf); color: var(--tx); font-size: 16px; }
  .empty { padding: 24px 8px; text-align: center; color: var(--mut); }
  .err { padding: 10px 12px; border-radius: 10px; background: #fde3d0; color: #6b2b00; margin: 8px 0; font-size: 14px; }
  .crumb { font-size: 13px; color: var(--mut); margin: 0 2px 8px; }
  `;
  const I_PDF = '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/></svg>';
  const I_DIR = '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/></svg>';
  const I_BACK = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 18l-6-6 6-6"/></svg>';
  const I_X = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>';

  let host, root, mainEl, titleEl;
  function mount() {
    host = document.createElement('div');
    root = host.attachShadow({ mode: 'open' });
    root.innerHTML = `<style>${CSS}</style><div class="app"><div class="top"><button class="ib" data-act="back" aria-label="Tilbake">${I_BACK}</button><h1>Vognopptak</h1><button class="ib" data-act="close" aria-label="Lukk og vis vanlig SharePoint">${I_X}</button></div><div class="main"></div></div>`;
    document.documentElement.appendChild(host);
    mainEl = root.querySelector('.main');
    titleEl = root.querySelector('h1');
    root.addEventListener('click', onClick);
    root.addEventListener('change', onChange);
    document.documentElement.style.overflow = 'hidden';
  }
  function unmount() { if (host) host.remove(); host = null; document.documentElement.style.overflow = ''; S.open = false; sessionStorage.setItem(OFF_KEY, '1'); showPill(); }

  // Liten knapp på vanlig SharePoint for å åpne snarveien
  function showPill() {
    if (document.getElementById('sp-snarvei-pill') || !document.body) return;
    const b = document.createElement('button');
    b.id = 'sp-snarvei-pill';
    b.type = 'button';
    b.textContent = 'Mobilvisning';
    b.style.cssText = 'position:fixed;right:12px;bottom:calc(84px + env(safe-area-inset-bottom));z-index:2147483000;height:40px;padding:0 16px;border-radius:20px;border:0;background:#c4610f;color:#fff;font:600 14px -apple-system,system-ui,sans-serif;box-shadow:0 2px 8px rgba(0,0,0,.35)';
    b.onclick = () => { b.remove(); sessionStorage.removeItem(OFF_KEY); open(); };
    document.body.appendChild(b);
  }

  function open() { S.open = true; if (!host) mount(); render(); load(); }
  // Bygg sti fra biblioteket ned til mappen i adressen, så «tilbake» virker
  if (startFolder && !hashParams.get('fd-tog')) {
    const parts = startFolder.slice(SITE.length + 1).split('/').filter(Boolean);
    S.view = 'mappe';
    S.path = parts.map((name, i) => ({ name: i === 0 && /^delte dokumenter$/i.test(name) ? 'Dokumenter' : name, rel: SITE + '/' + parts.slice(0, i + 1).join('/') }));
  }

  // ---------- data ----------
  async function ensureRoots() {
    if (S.roots) return;
    const f = await listFolders(LIB);
    S.roots = f.filter((x) => x.Name !== 'Forms').sort((a, b) => a.Name.localeCompare(b.Name, 'nb'));
    S.voRoot = S.roots.find((x) => /^vognopptak/i.test(x.Name)) || null;
  }
  async function loadVO() {
    S.files = null;
    if (!S.voRoot) throw new Error('Fant ikke mappen for vognopptak');
    try { S.files = await listFiles(S.voRoot.ServerRelativeUrl + '/' + folderName(S.day)); }
    catch (e) { S.files = []; } // mappen finnes ikke ennå for den dagen
  }
  async function load() {
    S.err = ''; S.loading = true; render();
    try {
      await ensureRoots();
      if (S.view === 'vo' || S.view === 'hjem') { await loadVO(); if (!S.libs) S.libs = await listLibs().catch(() => []); }
      if (S.view === 'sider' && !S.pages) S.pages = await listPages();
      if (S.view === 'sok') { S.sokRes = null; render(); S.sokRes = await searchSite(S.sok); }
      if (S.view === 'mappe') {
        const rel = S.path[S.path.length - 1].rel;
        const [dirs, files] = await Promise.all([listFolders(rel), listFiles(rel)]);
        S.folderData = { dirs: dirs.filter((x) => x.Name !== 'Forms'), files };
      }
    } catch (e) { S.err = 'Klarte ikke hente fra SharePoint (' + e.message + '). Er du innlogget?'; }
    S.loading = false; render();
  }

  // ---------- visning ----------
  function voRows() {
    const parsed = (S.files || []).map((f) => ({ f, p: parseVO(f.Name) })).filter((x) => x.p);
    // nyeste versjon per tog øverst, eldre versjoner under
    parsed.sort((a, b) => new Date(b.f.TimeCreated) - new Date(a.f.TimeCreated));
    const seen = new Set();
    parsed.forEach((x) => { x.newest = !seen.has(x.p.tog); seen.add(x.p.tog); });
    const mineSet = new Set(S.mine);
    let rows = parsed.filter((x) => S.visAlle || !mineSet.size || mineSet.has(x.p.tog));
    rows.sort((a, b) => (mineSet.has(b.p.tog) - mineSet.has(a.p.tog)) || (Number(a.p.tog) - Number(b.p.tog)) || (b.newest - a.newest));
    return { rows, total: parsed.length, mineSet };
  }

  function renderVO(withHeader) {
    const { rows, total, mineSet } = voRows();
    let h = '';
    if (withHeader) {
      const mineTxt = S.mine.length ? 'Dine tog: ' + S.mine.join(', ') : 'Skriv inn togene dine under';
      h += `<div class="today"><div class="l1">Vognopptak</div><div class="l2">${esc(dayText(S.day))}</div><div class="l3">${esc(mineTxt)}</div></div>`;
    }
    h += `<div class="chips">${[-1, 0, 1].map((n) => { const d = addDays(new Date(), n); const on = folderName(d) === folderName(S.day); return `<button class="chip ${on ? 'on' : ''}" data-act="day" data-n="${n}">${n === -1 ? 'I går' : n === 0 ? 'I dag' : 'I morgen'}</button>`; }).join('')}
      <button class="chip ${S.visAlle ? 'on' : ''}" data-act="alle">${S.visAlle ? 'Viser alle' : 'Vis alle'}</button></div>
      <div class="mineBox"><input type="text" inputmode="numeric" placeholder="Dine tog, f.eks. 5070, 5071" value="${esc(S.mine.join(', '))}" data-inp="mine" aria-label="Dine tognummer"></div>`;
    if (S.err) h += `<div class="err">${esc(S.err)}</div>`;
    if (S.files === null) return h + '<div class="empty">Henter …</div>';
    if (!total) return h + `<div class="empty">Ingen vognopptak i mappen ${esc(folderName(S.day))} ennå.</div>`;
    if (!rows.length) return h + `<div class="empty">Ingen vognopptak for ${esc(S.mine.join(', '))} denne dagen.<br><br><button class="chip" data-act="alle">Vis alle ${total}</button></div>`;
    h += '<div class="list">' + rows.map(({ f, p, newest }) => `<a class="row vo ${mineSet.has(p.tog) && newest ? 'mine' : ''} ${newest ? '' : 'old'}" href="${esc(encodeURI(f.ServerRelativeUrl))}" target="_blank" rel="noopener">
        <span class="tog">${esc(p.tog)}</span>
        <span class="t"><b>fra ${esc(p.fra)}</b><span>${esc(p.hva)} ${esc(p.tid)}${newest ? '' : ' · eldre versjon'}</span></span>
        <span class="ic">${I_PDF}</span></a>`).join('') + '</div>';
    return h;
  }

  function renderHjem() {
    let h = `<div class="mineBox"><input type="search" enterkeyhint="search" placeholder="Søk i alle dokumenter og sider" value="${esc(S.sok)}" data-inp="sok" aria-label="Søk"></div>`;
    if (S.err) h += `<div class="err">${esc(S.err)}</div>`;
    if (!S.roots) return h + '<div class="empty">Henter …</div>';
    const n = S.files ? voRows().rows.length : null;
    const mineTxt = S.mine.length ? 'Dine tog: ' + S.mine.join(', ') : 'Alle tog';
    h += `<div class="list"><button class="row" data-act="vo" style="box-shadow:inset 0 0 0 2px var(--acc)"><span class="ic">${I_PDF}</span><span class="t"><b>Vognopptak i dag</b><span>${esc(mineTxt)}${n != null ? ' · ' + n + ' dokument' + (n === 1 ? '' : 'er') : ''}</span></span><span class="n">›</span></button></div>`;
    h += '<div class="sec">Mapper</div><div class="list">' + S.roots.map((r) => `<button class="row" data-act="dir" data-rel="${esc(r.ServerRelativeUrl)}" data-name="${esc(r.Name)}"><span class="ic">${I_DIR}</span><span class="t"><b>${esc(r.Name)}</b></span><span class="n">${r.ItemCount}</span></button>`).join('') + '</div>';
    if (S.libs && S.libs.length) h += '<div class="sec">Andre biblioteker</div><div class="list">' + S.libs.map((r) => `<button class="row" data-act="dir" data-rel="${esc(r.ServerRelativeUrl)}" data-name="${esc(r.Name)}"><span class="ic">${I_DIR}</span><span class="t"><b>${esc(r.Name)}</b></span><span class="n">${r.ItemCount}</span></button>`).join('') + '</div>';
    h += `<div class="sec">Sider</div><div class="list"><button class="row" data-act="sider"><span class="ic">${I_PDF}</span><span class="t"><b>Sider og sjekklister</b><span>Kjøretøytyper, sjekklister, linjeboken …</span></span><span class="n">›</span></button></div>`;
    return h;
  }

  function renderMappe() {
    const cur = S.path[S.path.length - 1];
    let h = `<div class="crumb">${esc(S.path.map((p) => p.name).join(' › '))}</div>`;
    if (S.err) h += `<div class="err">${esc(S.err)}</div>`;
    if (!S.folderData) return h + '<div class="empty">Henter …</div>';
    const { dirs, files } = S.folderData;
    // datomapper (dd.mm.åååå): nyeste først; ellers alfabetisk
    const dateKey = (n) => { const m = n.match(/^(\d{2})\.(\d{2})\.(\d{4})$/); return m ? m[3] + m[2] + m[1] : null; };
    dirs.sort((a, b) => { const ka = dateKey(a.Name), kb = dateKey(b.Name); if (ka && kb) return kb.localeCompare(ka); if (ka) return -1; if (kb) return 1; return a.Name.localeCompare(b.Name, 'nb'); });
    files.sort((a, b) => a.Name.localeCompare(b.Name, 'nb', { numeric: true }));
    const today = folderName(new Date());
    h += '<div class="list">' + dirs.map((d) => `<button class="row" data-act="dir" data-rel="${esc(d.ServerRelativeUrl)}" data-name="${esc(d.Name)}" ${d.Name === today ? 'style="box-shadow:inset 0 0 0 2px var(--acc)"' : ''}><span class="ic">${I_DIR}</span><span class="t"><b>${esc(d.Name)}${d.Name === today ? ' · i dag' : ''}</b></span><span class="n">${d.ItemCount}</span></button>`).join('')
      + files.map((f) => `<a class="row" href="${esc(fileHref(f.ServerRelativeUrl, f.Name))}" target="_blank" rel="noopener"><span class="ic">${I_PDF}</span><span class="t"><b>${esc(f.Name.replace(/\.(pdf|docx?|xlsx?|pptx?)$/i, ''))}</b><span>${esc(new Date(f.TimeLastModified).toLocaleDateString('nb-NO'))}</span></span></a>`).join('') + '</div>';
    if (!dirs.length && !files.length) h += '<div class="empty">Tom mappe.</div>';
    return h;
  }

  function renderSider() {
    if (S.err) return `<div class="err">${esc(S.err)}</div>`;
    if (!S.pages) return '<div class="empty">Henter …</div>';
    return '<div class="list">' + S.pages.map((p) => `<a class="row" href="${esc(encodeURI(p.url))}"><span class="ic">${I_PDF}</span><span class="t"><b>${esc(p.title)}</b></span></a>`).join('') + '</div>';
  }
  function renderSok() {
    let h = `<div class="mineBox"><input type="search" enterkeyhint="search" placeholder="Søk i alle dokumenter og sider" value="${esc(S.sok)}" data-inp="sok" aria-label="Søk"></div>`;
    if (S.err) return h + `<div class="err">${esc(S.err)}</div>`;
    if (!S.sokRes) return h + '<div class="empty">Søker …</div>';
    if (!S.sokRes.length) return h + '<div class="empty">Ingen treff.</div>';
    return h + '<div class="list">' + S.sokRes.map((r) => `<a class="row" href="${esc(fileHref(r.url, r.url))}" ${/\.aspx$/i.test(r.url) ? '' : 'target="_blank" rel="noopener"'}><span class="ic">${/\.aspx$/i.test(r.url) ? I_DIR : I_PDF}</span><span class="t"><b>${esc(r.title)}</b><span>${esc((r.ext || 'side').toUpperCase())}${r.mod ? ' · ' + esc(new Date(r.mod).toLocaleDateString('nb-NO')) : ''}</span></span></a>`).join('') + '</div>';
  }

  // Appen forteller hvilke tog som er dine (dagens og de neste fra Dagsverk), så «Dine tog»
  // alltid er riktige – også når et dagsverk har flere tog eller går over to dager.
  window.__jobbSetMineTog = (list) => {
    const l = (list || []).map(trainNo).filter(Boolean);
    if (!l.length || l.join(',') === S.mine.join(',')) return;
    S.mine = l;
    try { localStorage.setItem(MINE_KEY, l.join(',')); } catch (e) { /* privat */ }
    if (S.open) render();
  };
  if (Array.isArray(window.__jobbMineTog)) window.__jobbSetMineTog(window.__jobbMineTog);

  function render() {
    if (!root) return;
    titleEl.textContent = S.view === 'mappe' ? S.path[S.path.length - 1].name : S.view === 'vo' ? 'Vognopptak' : S.view === 'sider' ? 'Sider' : S.view === 'sok' ? 'Søk' : 'Operativ driftsinfo';
    root.querySelector('[data-act=back]').style.visibility = S.view === 'hjem' ? 'hidden' : 'visible';
    const active = root.activeElement && root.activeElement.dataset && root.activeElement.dataset.inp;
    if (active) return; // ikke tegn om mens du skriver
    mainEl.innerHTML = S.view === 'mappe' ? renderMappe() : S.view === 'vo' ? renderVO(true) : S.view === 'sider' ? renderSider() : S.view === 'sok' ? renderSok() : renderHjem();
  }

  function onClick(e) {
    const b = e.target.closest('[data-act]');
    if (!b) return;
    const a = b.dataset.act;
    if (a === 'close') unmount();
    else if (a === 'back') {
      if (S.view === 'mappe' && S.path.length > 1) { S.path.pop(); S.folderData = null; mainEl.scrollTop = 0; load(); }
      else { S.view = 'hjem'; S.path = []; render(); load(); }
    } else if (a === 'vo') { S.view = 'vo'; mainEl.scrollTop = 0; render(); }
    else if (a === 'day') { S.day = addDays(new Date(), Number(b.dataset.n)); load(); }
    else if (a === 'alle') { S.visAlle = !S.visAlle; render(); }
    else if (a === 'sider') { S.view = 'sider'; mainEl.scrollTop = 0; load(); }
    else if (a === 'dir') { S.view = 'mappe'; S.path.push({ name: b.dataset.name, rel: b.dataset.rel }); S.folderData = null; mainEl.scrollTop = 0; load(); }
  }
  function onChange(e) {
    if (e.target.dataset.inp === 'sok') {
      S.sok = e.target.value.trim();
      e.target.blur();
      if (S.sok) { S.view = 'sok'; load(); } else { S.view = 'hjem'; render(); }
      return;
    }
    if (e.target.dataset.inp === 'mine') {
      S.mine = e.target.value.split(/[,\s]+/).map(trainNo).filter(Boolean);
      localStorage.setItem(MINE_KEY, S.mine.join(','));
      e.target.blur();
      render();
    }
  }

  // Åpne automatisk når du kommer fra TOPAS-skallet, ellers vis knappen
  if (S.open) open(); else showPill();
})();
