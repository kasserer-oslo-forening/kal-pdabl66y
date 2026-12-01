// ==UserScript==
// @name         TOPAS-skall
// @description  Kompakt mobilvisning av dagsverk, sanntid og sirkulærer i TOPAS
// @version      0.7.0
// @match        https://tog.personell.vy.no/*
// @match        https://tog.personell.vy.no/
// @run-at       document-idle
// @inject-into  page
// @noframes
// ==/UserScript==

(function () {
// SharePoint-området legges inn i appen (Innstillinger → Interne adresser), ikke i koden
const SP_SITE = () => (window.__jobbOppsett || {}).sp || '';
const SP_URL = () => (window.__jobbOppsett || {}).spUrl || 'https://nsbas.sharepoint.com';
  'use strict';
  if (window.__topasSkall) return;
  window.__topasSkall = true;

  const OFF_KEY = 'topas-skall-av';
  const TZ = 'Europe/Oslo';

  // ---------- hjelpere ----------
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const hm = (iso) => (iso ? new Date(iso).toLocaleTimeString('nb-NO', { hour: '2-digit', minute: '2-digit', timeZone: TZ }) : '');
  const dayLabel = (iso) => (iso ? new Date(iso).toLocaleDateString('nb-NO', { weekday: 'short', day: 'numeric', month: 'short', timeZone: 'UTC' }) : '');
  const isoDate = (iso) => (iso || '').slice(0, 10);
  const shortName = (n) => String(n || '').replace(/\s+stasjon$/i, '').replace(/\s+godsterminal$/i, '');
  const dur = (a, b) => { const m = Math.round((new Date(b) - new Date(a)) / 60000); return m > 0 ? `${Math.floor(m / 60)} t ${m % 60} m` : ''; };
  const fmtDelay = (d) => (d == null ? '' : d === 0 ? '0' : d > 0 ? '+' + d : '−' + Math.abs(d));
  const trainNo = (s) => String(s || '').replace(/\D/g, '');
  const now = () => Date.now();

  async function api(path) {
    const r = await fetch(path, { credentials: 'same-origin', headers: { accept: 'application/json' } });
    if (!r.ok) throw new Error(path + ' ' + r.status);
    const ct = r.headers.get('content-type') || '';
    if (!ct.includes('json')) throw new Error(path + ' ikke JSON');
    return r.json();
  }


  // ---------- telefonliste ----------
  // Kilde: «250219 Telefonliste lokpersonale Sør Norge.pdf» på CargoNets SharePoint (Operativ driftsinformasjon CN),
  // supplert med en kopi i «Dokumenter for togframføring». Lest 28.11.2026. Ligger bare i denne filen på telefonen din.
  const PHONEBOOK_DATE = '28.11.2026';
  // I appen Jobb kommer telefonlisten fra appen selv (importert fil), ikke fra skriptet.
  const PHONEBOOK = String(window.__jobbTlf || '').trim().split('\n').filter(Boolean).map((l) => { const [ln, fn, tel, depot] = l.split(';'); return { ln, fn, tel, depot }; });
  const norm = (s) => String(s || '').toLowerCase().normalize('NFKC').replace(/ö/g, 'ø').replace(/[éè]/g, 'e').replace(/ä/g, 'æ').replace(/[.\-]/g, ' ').replace(/\s+/g, ' ').trim();
  // Finn telefonnummer for et navn fra TOPAS (fornavn kan ha flere ledd, liste kan ha forkortelser)
  function lookupPhone(firstName, lastName) {
    const ln = norm(lastName), fnTokens = norm(firstName).split(' ').filter(Boolean);
    const cands = PHONEBOOK.filter((p) => norm(p.ln) === ln || norm(p.ln).split(' ').includes(ln) || ln.split(' ').includes(norm(p.ln)));
    if (!cands.length) return null;
    const score = (p) => { const t = norm(p.fn).split(' ').filter(Boolean); if (t[0] && t[0] === fnTokens[0]) return 2; return t.some((x) => x.length > 1 && fnTokens.includes(x)) ? 1 : 0; };
    const ranked = cands.map((p) => ({ p, s: score(p) })).filter((x) => x.s > 0).sort((a, b) => b.s - a.s);
    if (!ranked.length) return null;
    if (ranked.length > 1 && ranked[0].s === ranked[1].s) return null; // tvetydig: ikke gjett
    return ranked[0].p;
  }

  // ---------- Jobb-appen ----------
  // I appen er Dagsverk, Tog og Sirkulærer egne faner (egne nettvinduer). Appen setter
  // window.__jobbView før skriptet starter; da låses visningen og skallets egen meny skjules.
  const APP = typeof window.__jobbView === 'string' ? window.__jobbView : null;
  const toApp = (msg) => { try { window.webkit.messageHandlers.jobb.postMessage(msg); return true; } catch (e) { return false; } };

  // Dagens dato i Norge. TOPAS sin «curr» kan være neste dagsverk når dagens er ferdig.
  const osloToday = () => new Date().toLocaleDateString('sv-SE', { timeZone: 'Europe/Oslo' });
  const relLabel = (iso) => {
    if (!iso) return '';
    const d = Math.round((Date.parse(isoDate(iso)) - Date.parse(osloToday())) / 86400000);
    return d === 0 ? 'I dag' : d === -1 ? 'I går' : d === 1 ? 'I morgen' : dayLabel(iso);
  };
  const isToday = (p) => !!p && isoDate(p.date) === osloToday();

  // ---------- ATC-tabell (CargoNet C-70-GEN-0001 rev. 13.1, 05.09.2025) ----------
  // Lengde: still inn = hundre-meter (1–9). Tilsetningstid (T): etter lengde og bremsegruppe.
  // Retardasjon (R): etter bremseprosent og bremsegruppe. Største hastighet: km/t / 10.
  const ATC_T = [[100, 5, 12], [200, 6, 13], [300, 7, 14], [400, 8, 15], [460, 9, 16], [520, 10, 17], [570, 11, 18], [620, 12, 19], [670, 13, 20], [710, 14, 21], [750, 15, 22]];
  const ATC_R = [ // [fra %, til %, P-R, G]
    [30, 34, 29, 36], [35, 39, 33, 41], [40, 43, 36, 45], [44, 48, 39, 50], [49, 51, 42, 55], [52, 52, 44, 58], [53, 54, 45, 59], [55, 55, 46, 61],
    [56, 57, 47, 62], [58, 58, 48, 64], [59, 60, 49, 65], [61, 61, 50, 66], [62, 62, 51, 67], [63, 64, 52, 68], [65, 65, 53, 70], [66, 67, 54, 71],
    [68, 68, 55, 73], [69, 70, 56, 74], [71, 71, 57, 76], [72, 73, 58, 77], [74, 74, 59, 79], [75, 76, 60, 80], [77, 77, 61, 82], [78, 79, 62, 83],
    [80, 80, 63, 85], [81, 82, 64, 86], [83, 83, 65, 88], [84, 84, 66, 89], [85, 86, 67, 90], [87, 87, 68, 92], [88, 89, 69, 93], [90, 90, 70, 95],
    [91, 92, 71, 96], [93, 93, 72, 98], [94, 95, 73, 99], [96, 96, 74, 100], [97, 98, 75, null], [99, 99, 76, null], [100, 101, 77, null], [102, 102, 78, null],
    [103, 104, 79, null], [105, 106, 80, null], [107, 109, 82, null], [110, 112, 84, null], [113, 115, 86, null], [116, 118, 88, null], [119, 121, 90, null],
    [122, 124, 92, null], [125, 127, 94, null], [128, 130, 96, null], [131, 133, 98, null], [134, 136, 100, null], [137, 139, 102, null], [140, 142, 104, null]];
  const ATC_LOS = [ // løslokomotiv: type, brutto, dynamisk, bremset G/P/R, bremseprosent P/R
    ['BR 185', 84, 92, 77, 90, 126, 97, 136], ['BR 187', 86, 94, 78, 97, 132, 103, 140], ['BR 261', 80, 85, 70, 84, null, 99, null],
    ['BR 744.1', 80, 85, 63, 77, null, 90, null], ['CD 312/T68', 120, 133, 80, 86, null, 65, null], ['Di8', 82, 87, 49, 55, 68, 63, 78],
    ['ED 159', 123, 134, 122, 145, null, 108, null], ['El 14', 105, 130, 82, 90, null, 69, null], ['El 16', 84, 95, 62, 80, 125, 84, 131],
    ['El 18', 88, 96, 92, 104, 104, 108, 108], ['Skd 224', 36, 38, 34, 36, null, 94, null], ['Skd 226', 32, 34, 24, 51, null, 150, null],
    ['TME', 115, 120, 75, 78, 112, 65, 93]];
  const pad2 = (n) => String(n).padStart(2, '0'), pad3 = (n) => String(n).padStart(3, '0');
  function atc(v) {
    if (!v) return null;
    const g = /^G/i.test(v.bremsegruppe || '') ? 'G' : 'P';
    const out = { gruppe: g };
    if (v.sth) out.sth = pad2(Math.min(12, Math.floor(v.sth / 10)));
    if (v.lengde) {
      out.lengde = v.lengde > 900 ? null : String(Math.ceil(v.lengde / 100));
      const t = ATC_T.find((r) => v.lengde <= r[0]);
      out.t = t ? pad2(g === 'G' ? t[2] : t[1]) : null;
    }
    if (v.bremseprosent) {
      const r = ATC_R.find((x) => v.bremseprosent >= x[0] && v.bremseprosent <= x[1]);
      const val = r ? (g === 'G' ? r[3] : r[2]) : null;
      out.r = val == null ? null : pad3(val);
      if (v.bremseprosent > 142) out.r = pad3(104);
      if (v.bremseprosent < 30) out.rLav = true;
    }
    return out;
  }
  function atcTable() {
    const row = (c) => '<tr>' + c.map((x) => `<td>${x == null ? '' : esc(x)}</td>`).join('') + '</tr>';
    return `<div class="atct"><b>Tilsetningstid (T)</b><table><tr><th>Meter</th><th>P-R</th><th>G</th></tr>${ATC_T.map((r, i) => row([(i ? ATC_T[i - 1][0] + 1 : 1) + '–' + r[0], pad2(r[1]), pad2(r[2])])).join('')}</table>
      <b>Retardasjon (R)</b><table><tr><th>Brems-%</th><th>P-R</th><th>G</th></tr>${ATC_R.map((r) => row([r[0] === r[1] ? r[0] : r[0] + '–' + r[1], pad3(r[2]), r[3] == null ? '' : pad3(r[3])])).join('')}</table>
      <b>Løslokomotiv</b><table><tr><th>Type</th><th>Brutto</th><th>Dyn.</th><th>G</th><th>P</th><th>R</th><th>%P</th><th>%R</th></tr>${ATC_LOS.map(row).join('')}</table>
      <div class="xs dim">Lengde: still inn hundremeter (1–100 m = 1 … 801–900 m = 9). Største hastighet: km/t ÷ 10 (10 = 01 … 120 = 12). CargoNet C-70-GEN-0001 rev. 13.1.</div></div>`;
  }

  // ---------- tilstand ----------
  const S = {
    view: APP || 'dag', day: 'curr', dayAuto: true, info: {}, showAtc: false, plan: null, planAt: 0,
    trains: {}, // key `${id}|${date}` -> { data, at }
    train: null, // { id, date }
    circs: null, circQ: '', circFilter: 'naa',
    events: null, eventsAt: 0,
    err: '', loading: false,
    steder: [], fido: null, prognose: (() => { try { return localStorage.getItem('jobb-prognose') || 'gronn'; } catch (e) { return 'gronn'; } })(), editTel: null, togMeny: false, togFane: 'sanntid', traffic: {}, // ansattnummer som får nytt telefonnummer nå
  };

  // Telefonnumre du selv legger inn. Lagres bare i Safari på denne telefonen.
  const TEL_KEY = 'topas-skall-tlf';
  const tels = (() => { try { return JSON.parse(localStorage.getItem(TEL_KEY) || '{}'); } catch (e) { return {}; } })();
  // Hurtigreferanse for skifting: sporet loket står i og sporet stammen står i, per tog og dato
  const SKIFT_KEY = 'jobb-skift';
  const skift = (() => { try { return JSON.parse(localStorage.getItem(SKIFT_KEY) || '{}'); } catch (e) { return {}; } })();
  const saveSkift = () => { try { localStorage.setItem(SKIFT_KEY, JSON.stringify(skift)); } catch (e) { /* privat modus */ } };
  const saveTels = () => { try { localStorage.setItem(TEL_KEY, JSON.stringify(tels)); } catch (e) { /* privat modus */ } };
  const telHref = (n) => 'tel:' + String(n).replace(/[^\d+]/g, '');

  // ---------- stil ----------
  const CSS = `
  :host { all: initial; }
  * { box-sizing: border-box; }
  .app {
    --bg:#f3f6f5; --surf:#ffffff; --surf2:#e6eeeb; --hi:#d5ebe4; --line:#d3dfdb;
    --tx:#10201c; --mut:#4d615c; --dim:#6f827d; --acc:#0a6b58; --early:#0a6b58; --late:#a84d00;
    --warnbg:#fdf0dc; --warntx:#6b3d05; --you:#fff6c7; --youtx:#5b4a00; --badge:#ece3a3;
    position: fixed; inset: 0; z-index: 2147483000; background: var(--bg); color: var(--tx);
    font: 400 14px/1.3 -apple-system, BlinkMacSystemFont, "SF Pro Text", Inter, system-ui, sans-serif;
    font-variant-numeric: tabular-nums; display: flex; flex-direction: column;
    padding-top: env(safe-area-inset-top); -webkit-text-size-adjust: 100%;
  }
  @media (prefers-color-scheme: dark) {
    .app {
      --bg:#0b1816; --surf:#13241f; --surf2:#13241f; --hi:#1e3a33; --line:#1d332d;
      --tx:#e4eeeb; --mut:#a3b8b3; --dim:#7f9792; --acc:#7fd8c2; --early:#7fd8c2; --late:#f2a65a;
      --warnbg:#3a2a12; --warntx:#f6c98a; --you:#2a2a16; --youtx:#f3e27a; --badge:#3b3f22;
    }
  }
  button { font: inherit; color: inherit; background: none; border: 0; padding: 0; cursor: pointer; }
  .main { flex: 1; overflow-y: auto; -webkit-overflow-scrolling: touch; padding: 0 10px 12px; }
  .hdr { display: flex; align-items: center; gap: 10px; padding: 10px 6px 6px; }
  .hdr h1 { margin: 0; font-size: 19px; font-weight: 700; }
  .oppm { display: flex; align-items: center; gap: 14px; padding: 2px 6px 8px; }
  .oppm-tid { font-size: 44px; font-weight: 700; line-height: 1; letter-spacing: -.02em; font-variant-numeric: tabular-nums; color: var(--acc); }
  .oppm-txt { display: flex; flex-direction: column; font-size: 15px; } .oppm-txt span { font-size: 13px; color: var(--mut); }
  .delt { padding: 0 6px 8px; font-size: 13px; color: var(--mut); line-height: 1.5; } .delt .dn { font-weight: 700; color: var(--tx); }
  .delthdr { display: flex; align-items: center; gap: 12px; padding: 10px 12px; margin: 8px 0 6px; border-radius: 12px; background: var(--surf2); border-left: 4px solid var(--acc); }
  .delthdr.del2 { margin-top: 18px; }
  .delthdr .dh-tid { font-size: 24px; font-weight: 700; font-variant-numeric: tabular-nums; color: var(--acc); }
  .delthdr b { display: block; font-size: 16px; } .delthdr span { font-size: 13px; color: var(--mut); }
  .iconbtn[disabled] { opacity: .3; }
  .grow { flex: 1; min-width: 0; }
  .mut { color: var(--mut); } .dim { color: var(--dim); } .sm { font-size: 12px; } .xs { font-size: 11px; }
  .iconbtn { width: 40px; height: 40px; border-radius: 10px; background: var(--surf2); display: flex; align-items: center; justify-content: center; flex-shrink: 0; }
  .seg { display: grid; grid-template-columns: repeat(3, 1fr); gap: 3px; background: var(--surf2); border-radius: 10px; padding: 3px; margin: 2px 0 8px; }
  .seg button { height: 32px; border-radius: 8px; font-size: 13px; color: var(--mut); }
  .seg button.on { background: var(--acc); color: var(--bg); font-weight: 700; }
  .circban { display: flex; align-items: center; gap: 10px; width: 100%; text-align: left; padding: 14px 14px; margin: 0 0 10px; border-radius: 12px; background: #f08a00; color: #1a1000; font-size: 15px; }
  .circban b { font-size: 16px; } .circban .grow { font-size: 13px; opacity: .85; }
  .pinfo { display: flex; gap: 8px; align-items: baseline; padding: 4px 10px 8px 62px; font-size: 14px; color: var(--mut); list-style: none; }
  .pinfo .pico { color: var(--dim); }
  .plink { color: var(--acc); font-weight: 600; text-decoration: none; }
  .sref-wrap { margin: 0 0 10px; padding: 8px; border-radius: 14px; background: var(--surf2); }
  .sref-top { display: flex; align-items: center; gap: 6px; padding: 0 2px 8px; font-size: 15px; }
  .sref-top .lokre { width: 40px; height: 40px; background: var(--bg); }
  .sref-call { display: inline-flex; align-items: center; height: 40px; padding: 0 12px; border-radius: 10px; background: #34c759; color: #fff; font-weight: 700; font-size: 14px; text-decoration: none; }
  .sref-tl { display: inline-flex; gap: 4px; } .sref-tl input { width: 120px; height: 38px; border-radius: 8px; font-size: 16px; padding: 0 8px; }
  .sref-note { font-size: 13px; padding: 0 2px 8px; color: var(--late); font-weight: 600; } .sref-note.ok { color: var(--early); }
  .sref-chip { flex-shrink: 0; min-width: 44px; padding: 0 10px; border-radius: 12px; background: #000; color: #fff; font-weight: 800; font-size: 15px; font-variant-numeric: tabular-nums; border: 1px solid rgba(127,127,127,.35); }
  .chiprow { display: flex; justify-content: flex-end; gap: 6px; margin: 0 0 10px; } .chiprow .sref-chip { height: 44px; }
  .sref-mini { display: flex; align-items: center; gap: 8px; width: 100%; min-height: 44px; text-align: left; padding: 0 12px; margin: 0 0 10px; border-radius: 12px; background: var(--surf2); font-size: 14px; }
  .task.skjema { display: flex; align-items: center; gap: 10px; border: 1px dashed rgba(127,127,127,.5); }
  .task.skjema.due { border: 2px solid var(--late); background: rgba(242,166,90,.14); }
  .task.skjema.done { opacity: .8; border-style: solid; border-color: rgba(52,199,89,.6); }
  .task.skjema.err { border: 2px solid #d33; } .task.skjema.err .sk-sub { color: #d33; }
  .task.skjema.sending { opacity: .85; }
  .task.skjema .t-main { flex: 1; min-width: 0; } .task.skjema .sk-sub { white-space: normal; }
  .skban { margin: 0 0 10px; } .skban .task.skjema { background: var(--surf2); }
  .sk-btns { display: flex; gap: 6px; flex-shrink: 0; }
  .sk-btns button { min-width: 52px; height: 44px; border-radius: 10px; font-weight: 700; font-size: 15px; background: var(--acc); color: var(--bg); }
  .sk-btns button + button { background: var(--surf2); color: var(--tx); border: 1px solid rgba(127,127,127,.5); }
  .srefs { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .sref { position: relative; display: flex; flex-direction: column; align-items: center; justify-content: center; min-height: 84px; border-radius: 12px; background: #000; color: #fff; border: 1px solid rgba(127,127,127,.35); }
  .sref-lab { font-size: 12px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; opacity: .7; }
  .sref-val { font-size: 38px; font-weight: 800; line-height: 1.05; font-variant-numeric: tabular-nums; }
  .sref { width: 100%; font: inherit; }
  .sref-g { background: #1d6b3a; } .sref-g .sref-val { font-size: 26px; }
  .lokwrap { display: flex; gap: 6px; margin: 0 0 10px; } .lokwrap .lokban { margin: 0; flex: 1; min-width: 0; }
  .lokre { flex-shrink: 0; width: 44px; border-radius: 12px; background: var(--surf2); font-size: 20px; color: var(--acc); }
  .lokre[disabled] { opacity: .4; }
  .lokmeta { display: flex; align-items: center; gap: 8px; padding: 6px 4px 0; font-size: 13px; color: var(--mut, #888); }
  .lokmeta .tk { min-height: 36px; }
  .lokban { display: flex; align-items: center; gap: 8px; width: 100%; text-align: left; padding: 11px 12px; margin: 0 0 10px; border-radius: 12px; background: var(--surf2); font-size: 15px; }
  .info { background: var(--surf); border-radius: 12px; padding: 10px 12px; margin: 0 0 10px; }
  .irow { display: flex; gap: 10px; align-items: center; padding: 4px 0; }
  .ilab { width: 40px; flex-shrink: 0; font-size: 12px; font-weight: 700; text-transform: uppercase; letter-spacing: .04em; color: var(--mut); }
  .tk.sm { height: 32px; padding: 0 10px; font-size: 13px; }
  .atc { display: grid; grid-template-columns: repeat(4, 1fr); gap: 6px; margin: 6px 0 2px; }
  .atc div { background: var(--surf2); border-radius: 10px; padding: 6px 4px; text-align: center; }
  .atc span { display: block; font-size: 11px; color: var(--mut); }
  .atc b { font-size: 22px; font-variant-numeric: tabular-nums; }
  .atcbtn { margin-top: 8px; font-size: 13px; color: var(--acc); font-weight: 600; }
  .atct { margin-top: 8px; font-size: 12px; } .atct b { display: block; margin: 8px 0 4px; }
  .atct table { width: 100%; border-collapse: collapse; font-variant-numeric: tabular-nums; }
  .atct td, .atct th { border-bottom: 1px solid var(--line); padding: 3px 4px; text-align: left; }
  .rest { margin: 4px 0 20px; }
  .rrow { display: flex; gap: 10px; align-items: center; width: 100%; text-align: left; padding: 9px 6px; border-bottom: 1px solid var(--line); font-size: 15px; }
  .rrow .rt { width: 92px; font-variant-numeric: tabular-nums; color: var(--mut); font-size: 13px; }
  .warn { display: flex; align-items: center; gap: 8px; padding: 9px 12px; border-radius: 10px; background: var(--warnbg); color: var(--warntx); margin: 4px 0 8px; font-size: 13px; width: 100%; text-align: left; }
  .list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 2px; }
  .task { display: flex; align-items: center; gap: 10px; min-height: 46px; padding: 4px 10px; border-radius: 10px; width: 100%; text-align: left; }
  .task.drive { background: var(--surf); }
  .task.now { background: var(--hi); }
  .task.done { opacity: .55; }
  .t-time { width: 44px; flex-shrink: 0; display: flex; flex-direction: column; line-height: 1.15; }
  .t-time b { font-size: 14px; } .t-time span { font-size: 11px; color: var(--dim); }
  .t-main { flex: 1; min-width: 0; display: flex; flex-direction: column; line-height: 1.2; }
  .t-main b, .t-main span { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .t-main b { font-size: 14px; } .t-main span { font-size: 12px; color: var(--mut); }
  .t-main b.light { font-weight: 500; }
  .live { flex-shrink: 0; display: flex; flex-direction: column; align-items: flex-end; line-height: 1.2; }
  .live b { font-size: 13px; } .live span { font-size: 11px; color: var(--mut); }
  .pill { flex-shrink: 0; font-size: 11px; font-weight: 700; padding: 3px 7px; border-radius: 6px; background: var(--acc); color: var(--bg); }
  .early { color: var(--early); } .late { color: var(--late); }
  .badge { font-size: 11px; font-weight: 700; padding: 2px 6px; border-radius: 5px; background: var(--badge); color: var(--youtx); }
  .cols, .stop { display: flex; align-items: center; gap: 8px; padding: 0 10px; }
  .cols { height: 24px; font-size: 11px; font-weight: 600; color: var(--dim); text-transform: uppercase; letter-spacing: .04em; border-bottom: 1px solid var(--line); position: sticky; top: 0; background: var(--bg); z-index: 1; }
  .stop { height: 28px; border-radius: 8px; }
  .stop.pass { color: var(--dim); }
  .stop.cur { background: var(--hi); font-weight: 600; }
  .stop.you { background: var(--you); color: var(--youtx); }
  .dot { width: 8px; height: 8px; border-radius: 4px; flex-shrink: 0; }
  .c-name { flex: 1; min-width: 0; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; font-size: 14px; }
  .c-sp { width: 22px; text-align: right; font-size: 13px; color: var(--mut); }
  .stop.dwell { height: auto; min-height: 28px; padding-top: 4px; padding-bottom: 4px; }
  .fm { display: inline-block; margin-left: 5px; padding: 0 4px; border-radius: 4px; font-size: 10px; font-weight: 700; line-height: 15px; vertical-align: 1px; background: rgba(127,127,127,.25); color: var(--tx); }
  .fm-k { background: rgba(242,166,90,.3); } .fm-ok { background: rgba(52,199,89,.3); }
  .tdrow { list-style: none; padding: 2px 0 6px 20px; }
  .tdbtn { display: flex; align-items: center; gap: 10px; min-height: 44px; padding: 0 12px; border-radius: 12px; background: rgba(242,166,90,.18); border: 1px solid rgba(242,166,90,.6); font-size: 15px; font-weight: 600; color: var(--tx); }
  .tdbox { width: 20px; height: 20px; border-radius: 6px; border: 2px solid var(--late); }
  .c-sub { display: block; font-size: 11px; font-weight: 400; color: var(--mut); }
  .c-arr { display: block; font-size: 11px; font-weight: 400; color: var(--mut); line-height: 1.2; }
  .stop.dwell .c-pl, .stop.dwell .c-ac, .stop.dwell .c-dv { line-height: 1.2; } .c-arr.late { color: var(--late); } .c-arr.early { color: var(--early); }
  .c-pl { width: 42px; text-align: right; font-size: 13px; color: var(--mut); }
  .c-ac { width: 42px; text-align: right; font-size: 14px; font-weight: 600; }
  .stedinfo { margin: 2px 0 6px 60px; padding: 8px 10px; border-radius: 12px; background: var(--surf2); }
  .sted-top { display: flex; align-items: center; gap: 8px; font-size: 14px; } .sted-top .tk { min-height: 36px; }
  .sted-koder { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 6px; }
  .sk { display: inline-flex; flex-direction: column; padding: 4px 10px; border-radius: 10px; background: #000; color: #fff; border: 1px solid rgba(127,127,127,.35); }
  .sk span { font-size: 11px; opacity: .7; } .sk b { font-size: 22px; font-weight: 800; letter-spacing: .04em; font-variant-numeric: tabular-nums; }
  .sted-tlf { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 6px; } .sted-tlf .tk { min-height: 44px; }
  .stedlegg { margin: 2px 0 6px 60px; min-height: 44px; padding: 0 10px; font-size: 14px; color: var(--acc); text-align: left; }
  .progbar { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; padding: 4px 4px 8px; } .progbar .chips { margin: 0; }
  .c-dv { width: 28px; text-align: right; font-size: 13px; font-weight: 700; }
  .strike { text-decoration: line-through; }
  .ev { background: var(--warnbg); color: var(--warntx); border-radius: 10px; padding: 8px 12px; margin: 4px 0 8px; font-size: 13px; white-space: pre-line; }
  .search { width: 100%; height: 40px; padding: 0 12px; border-radius: 10px; border: 1px solid var(--line); background: var(--surf); color: var(--tx); font: inherit; font-size: 16px; }
  .chips { display: flex; gap: 6px; flex-wrap: wrap; margin: 8px 0; }
  .chips button { height: 32px; padding: 0 12px; border-radius: 16px; background: var(--surf2); color: var(--mut); font-size: 13px; }
  .chips button.on { background: var(--acc); color: var(--bg); font-weight: 700; }
  .circ { display: flex; flex-direction: column; gap: 2px; padding: 8px 10px; border-radius: 10px; background: var(--surf); width: 100%; text-align: left; }
  .circ .top { display: flex; justify-content: space-between; gap: 8px; font-size: 12px; color: var(--dim); }
  .circ b { font-size: 14px; } .circ span.rest { font-size: 12px; color: var(--mut); }
  .tabs { flex-shrink: 0; display: grid; grid-template-columns: repeat(4, 1fr); border-top: 1px solid var(--line); background: var(--surf); padding-bottom: env(safe-area-inset-bottom); }
  .tabs button { height: 52px; font-size: 13px; color: var(--mut); }
  .tabs button.on { color: var(--acc); font-weight: 700; }
  .tseg { display: flex; background: var(--surf2); border-radius: 10px; padding: 3px; margin: 0 0 8px; }
  .tseg button { flex: 1; height: 32px; border-radius: 8px; font-size: 14px; font-weight: 600; color: var(--mut); background: none; }
  .tseg button.on { background: var(--acc); color: var(--bg); }
  .trafikk { border-left: 3px solid var(--acc); margin-left: 6px; }
  .tr-st { display: flex; align-items: center; gap: 8px; min-height: 30px; padding: 2px 0 2px 10px; position: relative; }
  .tr-st::before { content: ''; position: absolute; left: -6px; top: 50%; width: 9px; height: 9px; margin-top: -4.5px; border-radius: 50%; background: var(--acc); }
  .tr-st.pass::before { width: 5px; height: 5px; left: -4px; margin-top: -2.5px; }
  .tr-st.pass .tr-nm { font-style: italic; font-weight: 400; color: var(--mut); }
  .tr-st.here { background: var(--hi); border-radius: 0 8px 8px 0; }
  .tr-nm { flex: 0 0 104px; font-size: 14px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .tr-ch, .tr-gap { display: flex; flex-wrap: wrap; gap: 4px; }
  .tr-gap { padding: 3px 0 3px 122px; position: relative; }
  .tr-gap::before { content: 'mellom'; position: absolute; left: 10px; top: 50%; transform: translateY(-50%); font-size: 11px; color: var(--dim); }
  .tr-gap .mt { border-style: dashed; }
  .mt { height: 26px; padding: 0 7px; border-radius: 6px; border: 1px solid var(--line); background: var(--surf); color: var(--tx); font-size: 13px; font-weight: 600; display: inline-flex; align-items: center; gap: 3px; font-variant-numeric: tabular-nums; }
  .mt .pil { font-size: 10px; color: var(--acc); }
  .mt.mot .pil { color: var(--late); }
  .mt.me { border: 2px solid #f0b400; }
  .togknapper { display: flex; gap: 6px; margin: 0 0 8px; }
  .tk { height: 40px; padding: 0 14px; border-radius: 10px; background: var(--surf2); color: var(--tx); font-size: 14px; font-weight: 600; display: inline-flex; align-items: center; justify-content: center; text-decoration: none; }
  .tk-fido { flex: 1; background: var(--acc); color: var(--bg); }
  .togmeny { display: grid; grid-template-columns: repeat(2, 1fr); gap: 6px; margin: 0 0 10px; }
  .vo-link { display: flex; align-items: center; gap: 10px; min-height: 44px; padding: 8px 12px; margin: 0 0 8px; border-radius: 10px; background: var(--surf); color: var(--tx); text-decoration: none; font-size: 14px; }
  .vo-link span:nth-child(2) { flex: 1; color: var(--mut); }
  .people { background: var(--surf); border-radius: 12px; padding: 8px 10px; margin: 0 0 8px; display: flex; flex-direction: column; gap: 8px; }
  .person { display: flex; align-items: center; gap: 10px; }
  .person b { font-size: 14px; }
  .call, .addtel { flex-shrink: 0; min-width: 56px; height: 36px; padding: 0 12px; border-radius: 18px; display: flex; align-items: center; justify-content: center; font-size: 13px; font-weight: 700; text-decoration: none; }
  .call { background: var(--acc); color: var(--bg); }
  .addtel { background: var(--surf2); color: var(--acc); border: 1px solid var(--line); }
  .empty { padding: 24px 12px; text-align: center; color: var(--mut); }
  .err { margin: 6px 0; padding: 8px 12px; border-radius: 10px; background: var(--warnbg); color: var(--warntx); font-size: 13px; }
  /* ---- Ryddigere Dagsverk (Tor 1.12.2026, se jobb-ios/DESIGN.md): systemfarger, én gruppert liste som i Apples apper ---- */
  .app { --bg:#f2f2f7; --surf:#ffffff; --surf2:#e5e5ea; --hi:#e3f1ec; --line:rgba(60,60,67,.18); --tx:#000; --mut:rgba(60,60,67,.6); --dim:rgba(60,60,67,.45); font-size: 15px; }
  @media (prefers-color-scheme: dark) { .app { --bg:#000; --surf:#1c1c1e; --surf2:#2c2c2e; --hi:#123a31; --line:rgba(84,84,88,.6); --tx:#fff; --mut:rgba(235,235,245,.6); --dim:rgba(235,235,245,.4); } }
  .main { padding: 0 16px 16px; }
  .hdr { padding: 12px 0 4px; }
  .hdr h1 { font-size: 22px; letter-spacing: -.01em; }
  .iconbtn { width: 36px; height: 36px; border-radius: 18px; background: var(--surf2); color: var(--acc); font-size: 20px; font-weight: 600; }
  .oppm { padding: 6px 0 14px; gap: 14px; }
  .oppm-tid { font-size: 48px; }
  .oppm-txt b { font-size: 17px; } .oppm-txt span { font-size: 14px; }
  .sechdr { font-size: 13px; color: var(--mut); text-transform: uppercase; letter-spacing: .02em; padding: 14px 4px 6px; }
  .list { background: var(--surf); border-radius: 14px; overflow: hidden; gap: 0; margin: 0 0 12px; }
  .list > li { position: relative; }
  .list > li:not(:first-child):not(.pinfo)::before { content: ''; position: absolute; top: 0; left: 70px; right: 0; height: 1px; transform: scaleY(.5); background: var(--line); }
  .task, .task.drive { background: transparent; border-radius: 0; min-height: 50px; padding: 6px 14px; gap: 12px; }
  .task.skjema .t-main b { white-space: normal; }
  .task.now { background: var(--hi); box-shadow: inset 4px 0 0 var(--acc); }
  .task.done { opacity: .45; }
  .t-time { width: 46px; } .t-time b { font-size: 15px; } .t-time span { font-size: 12px; }
  .t-main b { font-size: 16px; font-weight: 600; } .t-main b.light { font-weight: 400; } .t-main span { font-size: 13px; }
  .pill { font-size: 12px; padding: 4px 8px; border-radius: 10px; }
  .pinfo { padding: 0 14px 10px 72px; margin-top: -4px; font-size: 13px; }
  .task.skjema, .task.skjema.due, .task.skjema.done, .task.skjema.err { border: 0; border-radius: 0; background: transparent; }
  .task.skjema.due { background: rgba(255,149,0,.12); box-shadow: inset 4px 0 0 #ff9500; }
  .task.skjema .t-time span { color: #ff9500; font-weight: 600; }
  .task.skjema.err .t-time span { color: #ff3b30; }
  .sk-btns button { min-width: 50px; height: 36px; border-radius: 18px; font-size: 15px; }
  .sk-btns button + button { border: 0; background: var(--surf2); }
  .skban .task.skjema { background: var(--surf); border-radius: 14px; }
  .vo-link { background: var(--surf); border-radius: 14px; min-height: 52px; padding: 8px 14px; margin: 0 0 12px; gap: 12px; }
  .vo-link { display: grid; grid-template-columns: 1fr auto; row-gap: 2px; }
  .vo-link b { font-size: 13px; font-weight: 600; color: var(--mut); text-transform: uppercase; letter-spacing: .02em; grid-column: 1; }
  .vo-link span:nth-child(2) { font-size: 15px; color: var(--tx); grid-column: 1; }
  .vo-link span:nth-child(3) { grid-column: 2; grid-row: 1 / span 2; align-self: center; color: var(--dim); }
  .lokban, .sref-mini { background: var(--surf); border-radius: 14px; }
  .lokre { background: var(--surf); border-radius: 14px; }
  .info, .people, .circ { border-radius: 14px; }
  .warn, .ev, .err { border-radius: 14px; padding: 12px 14px; font-size: 14px; }
  .stedinfo { margin: 0 14px 10px 72px; }
  .stedlegg { margin: 0 0 4px 58px; }
  .oppdatert { text-align: center; padding: 4px 0 8px; }
  .task.drive { -webkit-touch-callout: none; -webkit-user-select: none; user-select: none; }
  .lpmeny-bg { position: fixed; inset: 0; background: rgba(0,0,0,.25); z-index: 10; }
  .lpmeny { position: fixed; left: 12px; right: 12px; bottom: calc(12px + env(safe-area-inset-bottom)); z-index: 11; background: var(--surf); border-radius: 16px; overflow: hidden; box-shadow: 0 8px 30px rgba(0,0,0,.25); }
  .lpmeny .lp-tit { padding: 10px 16px; font-size: 13px; color: var(--mut); text-align: center; border-bottom: 1px solid var(--line); }
  .lpmeny button, .lpmeny a { display: block; width: 100%; min-height: 50px; padding: 0 16px; font-size: 17px; color: var(--acc); text-align: center; text-decoration: none; line-height: 50px; border-bottom: 1px solid var(--line); }
  .lpmeny .lp-av { font-weight: 600; border-bottom: 0; }
  `;

  // ---------- DOM ----------
  let host, root, mainEl;
  function mount() {
    host = document.createElement('div');
    host.id = 'topas-skall';
    root = host.attachShadow({ mode: 'open' });
    root.innerHTML = APP ? `<style>${CSS}</style><div class="app"><div class="main"></div></div>` : `<style>${CSS}</style><div class="app"><div class="main"></div><nav class="tabs" aria-label="Meny">
      <button data-act="tab" data-v="dag">Dagsverk</button>
      <button data-act="tab" data-v="tog">Tog</button>
      <button data-act="tab" data-v="sirk">Sirkulærer</button>
      <button data-act="tab" data-v="lenker">Lenker</button></nav></div>`;
    document.documentElement.appendChild(host);
    mainEl = root.querySelector('.main');
    root.addEventListener('click', onClick);
    // Langt trykk på et tog i Dagsverk: liten meny (design-review 1.12.2026)
    let lpT = null, lpSkip = false;
    root.addEventListener('pointerdown', (e) => {
      const b = e.target.closest('.task.drive[data-act="train"]');
      if (!b) return;
      clearTimeout(lpT);
      lpT = setTimeout(() => { lpSkip = true; S.meny = { id: b.dataset.id, date: b.dataset.date }; render(); }, 500);
    });
    for (const ev of ['pointerup', 'pointercancel', 'pointermove']) root.addEventListener(ev, (e) => { if (ev !== 'pointermove' || Math.abs(e.movementY) > 4) clearTimeout(lpT); });
    root.addEventListener('click', (e) => { if (lpSkip) { lpSkip = false; e.stopPropagation(); e.preventDefault(); } }, true);
    root.addEventListener('contextmenu', (e) => { if (e.target.closest('.task.drive')) e.preventDefault(); });
    root.addEventListener('input', onInput);
    root.addEventListener('change', (e) => {
      const f = e.target.dataset && e.target.dataset.skift;
      if (!f) return;
      const k = e.target.dataset.key;
      skift[k] = { ...(skift[k] || {}), [f]: e.target.value };
      // rydd bort gamle tog (over 3 dager)
      const cut = new Date(Date.now() - 3 * 864e5).toISOString().slice(0, 10);
      for (const x of Object.keys(skift)) if ((x.split('|').pop() || '') < cut) delete skift[x];
      saveSkift();
      render();
    });
    document.documentElement.style.overflow = 'hidden';
  }

  function unmount() {
    if (host) host.remove();
    host = null;
    document.documentElement.style.overflow = '';
    showReturnPill();
  }

  // Liten knapp i original-TOPAS for å gå tilbake til skallet (viser også feil)
  // Appen skjuler vanlig TOPAS (stilen jobb-skjul) til skallet er på plass. Når skallet
  // ikke kan vises (innlogging, feil, en original TOPAS-side), må siden vises igjen.
  const unhide = () => { const st = document.getElementById('jobb-skjul'); if (st) st.remove(); };

  function showReturnPill(text) {
    unhide();
    const old = document.getElementById('topas-skall-pill');
    if (old) { old.textContent = text || 'Skall'; return; }
    if (!document.body) return;
    const b = document.createElement('button');
    b.id = 'topas-skall-pill';
    b.textContent = text || 'Skall';
    b.setAttribute('aria-label', 'Tilbake til kompakt visning');
    b.style.cssText = 'position:fixed;right:12px;bottom:calc(84px + env(safe-area-inset-bottom));z-index:2147483000;height:40px;padding:0 16px;border-radius:20px;border:0;background:#0a6b58;color:#fff;font:600 14px -apple-system,system-ui,sans-serif;box-shadow:0 2px 8px rgba(0,0,0,.3)';
    b.onclick = () => { sessionStorage.removeItem(OFF_KEY); b.remove(); start(); };
    document.body.appendChild(b);
  }

  function openOriginal(path) {
    unhide();
    sessionStorage.setItem(OFF_KEY, '1');
    unmount();
    if (path) {
      if (location.pathname + location.hash === path) return;
      location.href = path;
    }
  }

  // ---------- data ----------
  async function loadPlan(force) {
    if (!force && S.plan && now() - S.planAt < 60000) return;
    S.plan = await api('/api/day-plan');
    S.planAt = now();
    // Velg dagen som faktisk er i dag, så lenge du ikke selv har valgt en annen
    if (S.dayAuto) S.day = autoDay();
    tellAppNext();
  }

  // Dagen som skal vises: et dagsverk som fortsatt pågår (også når toget er forsinket forbi
  // planlagt slutt) går foran dagens dato.
  function autoDay() {
    const t0 = now();
    const going = ['prev', 'curr', 'next'].find((x) => { const p = S.plan && S.plan[x]; return p && tasksOf(p).some((t) => taskOngoing(t, p, t0)); });
    return going || ['prev', 'curr', 'next'].find((x) => isToday(S.plan && S.plan[x])) || 'curr';
  }
  function curPlan() { return S.plan && S.plan[S.day]; }

  function tasksOf(plan) {
    const out = [];
    for (const d of (plan && plan.dutyAggregates) || []) for (const t of d.taskAggregates || []) out.push(t);
    return out.sort((a, b) => new Date(a.startTime) - new Date(b.startTime));
  }

  async function loadTrain(id, date, force) {
    const k = id + '|' + date;
    const c = S.trains[k];
    if (!force && c && now() - c.at < 30000) return c.data;
    const data = await api(`/api/departure?trainId=${encodeURIComponent(id)}&date=${encodeURIComponent(date)}`);
    S.trains[k] = { data, at: now() };
    return data;
  }

  async function loadTraffic(id, date, force) {
    const k = id + '|' + date;
    const c = S.traffic[k];
    if (!force && c && now() - c.at < 30000) return c.data;
    const data = await api(`/api/stretch-overview?trainId=${encodeURIComponent(id)}&countryCode=NO&nominalDate=${encodeURIComponent(date)}`);
    S.traffic[k] = { data, at: now() };
    return data;
  }

  async function loadEvents() {
    if (S.events && now() - S.eventsAt < 300000) return;
    try { S.events = await api('/api/events'); S.eventsAt = now(); } catch (e) { /* driftsmeldinger er valgfrie */ }
  }

  async function loadCircs() { if (!S.circs || now() - (S.circsAt || 0) > 10 * 60e3) { S.circs = await api('/api/circulars'); S.circsAt = now(); } }
  // Samme regel som TOPAS: sirkulærer du er mottaker av og ikke har kvittert
  const unackCircs = () => (S.circs || []).filter((c) => c.isRecipient && !(c.circularAck && c.circularAck.isAcknowledged));
  function circBanner() {
    const u = unackCircs();
    if (!u.length) return '';
    return `<button class="circban" data-act="orig" data-path="/resources/order-control"><b>${u.length} ${u.length === 1 ? 'sirkulære' : 'sirkulærer'} må kvitteres</b><span class="grow">${esc(u.map((c) => c.circularId).join(', '))}</span>Les ›</button>`;
  }

  // Omkjøring (f.eks. annet spor Sandvika–Asker): TOPAS sorterer stasjonene etter plantid og
  // blander inn den andre kjøreveien, så stasjoner du har passert havner etter der du er.
  // Her sorteres passerte stasjoner etter faktisk tid, og stasjoner på den planlagte veien som
  // toget ikke kjørte (ingen faktisk tid, men beregnet tid før siste passering) legges til side.
  const actT = (s) => { const x = s.actualDepartureTime || s.actualArrivalTime; return x ? new Date(x).getTime() : null; };
  const expT = (s) => { const x = s.estimatedDepartureTime || s.estimatedArrivalTime || s.scheduledDepartureTime || s.scheduledArrivalTime; return x ? new Date(x).getTime() : null; };
  function arrangeStops(stops) {
    const idx = stops.map((s, i) => ({ s, i, a: actT(s) }));
    const acts = idx.filter((x) => x.a != null);
    let ordered = true;
    for (let k = 1; k < acts.length; k++) if (acts[k].a < acts[k - 1].a - 60e3) { ordered = false; break; }
    if (ordered) {
      const last = acts.length ? acts[acts.length - 1].i : -1;
      return { list: idx, last, rerouted: false, skipped: [] };
    }
    const passed = [...acts].sort((x, y) => x.a - y.a);
    const lastA = passed[passed.length - 1].a;
    const maxI = Math.max(...acts.map((x) => x.i));
    const rest = idx.filter((x) => x.a == null);
    const skipped = rest.filter((x) => x.i < maxI && (expT(x.s) || 0) < lastA);
    const upcoming = rest.filter((x) => !skipped.includes(x)).sort((x, y) => (expT(x.s) || 0) - (expT(y.s) || 0) || x.i - y.i);
    const list = [...passed, ...upcoming];
    return { list, last: passed[passed.length - 1].i, lastPos: passed.length - 1, rerouted: true, skipped: skipped.map((x) => x.s) };
  }

  // «Grønn bølge»-prognose: fra siste faktiske passering kjører toget planlagt kjøretid mellom
  // stasjonene. Kryssinger bortfaller så lenge toget er forsinket (oppholdet kortes ned til 1 min),
  // men det går aldri fra en stasjon der det står etter planen (kryssing eller stopp) før rutetid.
  // Kommer du tidlig til en oppsatt kryssing, står du til rutetid.
  function greenWave(stops, ar, curPos) {
    const out = new Map();
    if (curPos < 0) return out;
    const t = (x) => (x ? new Date(x).getTime() : null);
    const cur = ar.list[curPos].s;
    let prevDep = t(cur.actualDepartureTime) || t(cur.actualArrivalTime);
    let prevSDep = t(cur.scheduledDepartureTime) || t(cur.scheduledArrivalTime);
    if (prevDep == null || prevSDep == null) return out;
    // Står du på en stasjon med oppsatt opphold (kryssing)? TOPAS fører ofte samme tid som
    // ankomst og avgang når toget kommer inn, så «avgang» regnes som ekte bare når den er
    // senere enn ankomsten. Ellers står du til rutetid (minst 1 min).
    const cArr = t(cur.actualArrivalTime), cDep = t(cur.actualDepartureTime);
    const cSArr = t(cur.scheduledArrivalTime) || prevSDep;
    const curDwell = prevSDep - cSArr >= 60e3;
    const ikkeGaatt = cDep == null || (cArr != null && cDep - cArr < 30e3);
    if (ikkeGaatt && (curDwell || (!cur.justPassingThrough && cDep == null))) {
      prevDep = Math.max(prevSDep, (cArr ?? prevDep) + 60e3);
      out.set(ar.list[curPos].i, { arr: cArr ?? prevDep, dep: prevDep, dv: Math.round((prevDep - prevSDep) / 60e3), stop: true, cur: true });
    }
    for (let k = curPos + 1; k < ar.list.length; k++) {
      const s = ar.list[k].s;
      const sArr = t(s.scheduledArrivalTime) || t(s.scheduledDepartureTime);
      const sDep = t(s.scheduledDepartureTime) || sArr;
      if (sArr == null) continue;
      const run = Math.max(0, sArr - prevSDep);
      const arr = prevDep + run;
      // Står toget etter planen (avgang etter ankomst), er det en kryssing eller et stopp:
      // da går det aldri før rutetid, uansett hva TOPAS sier om «kjører forbi».
      const stop = sDep - sArr >= 60e3;
      const dep = stop ? Math.max(sDep, arr + 60e3) : arr;
      out.set(ar.list[k].i, { arr, dep, dv: Math.round((dep - sDep) / 60e3), stop });
      prevDep = dep; prevSDep = sDep;
    }
    return out;
  }

  function trainStatus(data) {
    if (!data || !data.stops) return null;
    const ar = arrangeStops(data.stops);
    const last = ar.last;
    const lastStop = data.stops[data.stops.length - 1];
    const finished = !!actT(lastStop) && last === data.stops.length - 1;
    return { last, finished, started: last >= 0, pos: last >= 0 ? shortName(data.stops[last].stopName) : '', delay: data.delayInMinutes, rerouted: ar.rerouted };
  }

  // ---------- visninger ----------
  function taskTitle(t) {
    const d = t.display || '';
    switch (t.type) {
      case 'DRIVING.TRAIN': return 'Kjør ' + d;
      case 'P1.PREPARATION.TASK': return 'Uttak ' + String(t.display2 || '').replace(/[[\]]/g, '');
      case 'D2.DISPOSAL.TASK': return 'Innsett ' + String(t.display2 || '').replace(/[[\]]/g, '');
      default: return d || t.externalType || t.type;
    }
  }
  function taskSub(t) {
    const a = shortName(t.startStationName || t.startStation), b = shortName(t.endStationName || t.endStation);
    let s = a && b && a !== b ? `${a} → ${b}` : a || b;
    if (t.type === 'ATTENDANCE.TASK' && t.display2) s += ' · ' + String(t.display2).replace(/[[\]]/g, '').replace('-', ' → ');
    return s;
  }

  // Kollegaer på togene dine denne dagen: fra dagsverket og fra sanntid per tog
  function colleagues(p) {
    if (!p) return [];
    const me = p.employeeId;
    const date = isoDate(p.date);
    const mine = tasksOf(p).filter((t) => t.type === 'DRIVING.TRAIN');
    const seen = new Map();
    const add = (x) => {
      if (!x || !x.employeeNumber || x.employeeNumber === me) return;
      const key = x.employeeNumber + '|' + x.trainId;
      if (seen.has(key)) return;
      const leg = mine.find((t) => trainNo(t.display) === trainNo(x.trainId));
      let rel = 'på ' + x.trainId, kind = 'other';
      if (leg && x.endStation === leg.startStation) { kind = 'before'; rel = `kjører ${x.trainId} før deg, du tar over på ${shortName(leg.startStationName)}`; }
      else if (leg && x.startStation === leg.endStation) { kind = 'after'; rel = `tar over ${x.trainId} etter deg på ${shortName(leg.endStationName)}`; }
      else if (x.startStation && x.endStation) rel = `${x.trainId} ${x.startStation}–${x.endStation}`;
      const hit = lookupPhone(x.firstName, x.lastName);
      seen.set(key, { emp: x.employeeNumber, name: [x.firstName, x.lastName].filter(Boolean).join(' '), role: x.roleOnBoard || '', duty: x.dutyId || '', gsmr: x.gsmrNumber || '', listTel: hit ? hit.tel : '', rel, kind, train: trainNo(x.trainId), leg, legStart: leg && shortName(leg.startStationName), legEnd: leg && shortName(leg.endStationName), role2: x.roleOnBoard || '', verne: x.isVerneombud, akan: x.isAkanContact });
    };
    for (const t of tasksOf(p)) { const s = t.staffOnboardAggregate; (Array.isArray(s) ? s : s ? [s] : []).forEach(add); }
    for (const t of mine) { const c = S.trains[trainNo(t.display) + '|' + date]; ((c && c.data && c.data.staffOnboardAggregate) || []).forEach(add); }
    return [...seen.values()];
  }

  // Kollega som infolinje i dagslista; navnet ringer (nummer fra telefonlista)
  const PERSON = '\u0000P\u0000';
  const roleName = (r) => ({ CONDUCTOR: 'konduktør', DRIVER: 'lokfører', TRAINEE: 'aspirant' }[String(r).toUpperCase()] || String(r).toLowerCase());
  function personLine(text, c) {
    const tel = tels[c.emp] || c.listTel;
    const name = tel ? `<a class="plink" href="${esc(telHref(tel))}">${esc(c.name || 'Ukjent')}</a>` : `<b>${esc(c.name || 'Ukjent')}</b>`;
    return `<li class="pinfo"><span class="pico" aria-hidden="true">↳</span><span>${text.replace(PERSON, name)}${c.duty ? ` <span class="dim">· dv ${esc(c.duty)}</span>` : ''}</span></li>`;
  }

  function renderPeople(list) {
    if (!list.length) return '';
    return `<section class="people" aria-label="Kollegaer"><div class="xs dim" style="padding:0 2px 4px;font-weight:600;text-transform:uppercase;letter-spacing:.04em">Jobber med deg · ${list.length}</div>` + list.map((c) => {
      const own = tels[c.emp] || c.listTel;
      const editing = S.editTel === c.emp;
      const badges = (c.verne ? ' · verneombud' : '') + (c.akan ? ' · AKAN' : '');
      let right = '';
      if (editing) right = '';
      else if (own) right = `<a class="call" href="${esc(telHref(own))}">Ring</a>`;
      else if (c.gsmr) right = `<a class="call" href="${esc(telHref(c.gsmr))}">GSM-R</a>`;
      else right = `<button class="addtel" data-act="addtel" data-emp="${esc(c.emp)}">+ nr</button>`;
      return `<div class="person"><div class="grow"><b>${esc(c.name || 'Ukjent')}</b>
        <div class="xs mut">${esc(c.role)}${c.duty ? ' · dagsverk ' + esc(c.duty) : ''}${esc(badges)}</div>
        <div class="xs mut">${esc(c.rel)}</div>
        ${own && !editing ? `<div class="xs"><a href="${esc(telHref(own))}" style="color:var(--acc)">${esc(own)}</a> <button class="xs dim" data-act="addtel" data-emp="${esc(c.emp)}" style="text-decoration:underline">endre</button></div>` : ''}
        ${editing ? `<div style="display:flex;gap:6px;margin-top:6px"><input class="search" style="height:36px" type="tel" inputmode="tel" placeholder="Mobilnummer" value="${esc(own || '')}" data-telinp="1" aria-label="Mobilnummer til ${esc(c.name)}"><button class="addtel" data-act="savetel" data-emp="${esc(c.emp)}">Lagre</button></div>` : ''}
        </div>${right}</div>`;
    }).join('') + '</section>';
  }

  // Delt dagsverk: del 1 slutter et annet sted enn den starter (f.eks. Alnabru → KRS), og del 2
  // starter der neste dag. Gir [del1, del2] som { key, p, duties, tasks }, eller bare én del.
  function dayPart(k) {
    const p = S.plan && S.plan[k];
    const tasks = tasksOf(p);
    return p ? { key: k, p, duties: p.dutyAggregates || [], tasks } : null;
  }
  function splitPair(k) {
    const order = ['prev', 'curr', 'next'], i = order.indexOf(k);
    const me = dayPart(k);
    if (!me || !me.tasks.length) return me ? [me] : [];
    const linked = (a, b) => {
      if (!a || !b || !a.tasks.length || !b.tasks.length) return false;
      const aFirst = a.tasks[0], aLast = a.tasks[a.tasks.length - 1], bFirst = b.tasks[0];
      const away = aLast.endStation && aLast.endStation !== aFirst.startStation;
      const gap = new Date(bFirst.startTime) - new Date(aLast.endTime);
      return away && bFirst.startStation === aLast.endStation && gap > 0 && gap < 22 * 3600e3;
    };
    const nxt = i < 2 ? dayPart(order[i + 1]) : null;
    if (linked(me, nxt)) return [me, nxt];
    const prv = i > 0 ? dayPart(order[i - 1]) : null;
    if (linked(prv, me)) return [prv, me];
    return [me];
  }

  function renderDag() {
    const p = curPlan();
    const parts = splitPair(S.day);
    const delt = parts.length === 2;
    const allDuties = parts.flatMap((x) => x.duties);
    const first = allDuties[0], lastPart = parts[parts.length - 1];
    const lastD = lastPart && lastPart.duties[lastPart.duties.length - 1];
    const lastTask = lastPart && lastPart.tasks[lastPart.tasks.length - 1];
    const label = {};
    for (const k of ['prev', 'curr', 'next']) label[k] = relLabel(S.plan && S.plan[k] && S.plan[k].date) || { prev: 'Forrige', curr: 'Denne', next: 'Neste' }[k];
    const nums = parts.map((x) => x.duties.map((d) => d.dutyId).join(', ')).filter(Boolean);
    const ord = ['prev', 'curr', 'next'], di = ord.indexOf(S.day);
    const dayNav = `<button class="iconbtn" data-act="day" data-v="${ord[di - 1] || ''}" ${di > 0 ? '' : 'disabled'} aria-label="${esc(label[ord[di - 1]] || 'Forrige dag')}">‹</button>` +
      `<button class="iconbtn" data-act="day" data-v="${ord[di + 1] || ''}" ${di < 2 ? '' : 'disabled'} aria-label="${esc(label[ord[di + 1]] || 'Neste dag')}">›</button>`;
    let h = `<div class="hdr"><div class="grow"><h1>${nums.length ? 'Dagsverk ' + esc(nums.join(' → ')) : 'Dagsverk'}</h1>${S.day !== 'curr' ? `<div class="sm" style="color:var(--late);font-weight:600">${esc(label[S.day])}</div>` : ''}</div>
      ${dayNav}<button class="iconbtn" data-act="refresh" aria-label="Oppdater">${ICON_REFRESH}</button></div>`;
    if (first) {
      const sluttTid = lastTask && new Date(lastTask.endTime) > new Date(lastD.endTime) ? lastTask.endTime : lastD.endTime;
      h += `<div class="oppm"><div class="oppm-tid">${hm(first.startTime)}</div>
        <div class="oppm-txt"><b>Oppmøte ${esc(shortName(first.startStationName))}</b><span>${esc(dayLabel(parts[0].p.date))}</span>${delt ? '' : `<span>Ferdig ${hm(sluttTid)} · ${dur(first.startTime, sluttTid)}</span>`}</div></div>`;
    }
    if (S.err) h += `<div class="err">${esc(S.err)}</div>`;
    for (const x of parts) {
      if (x.p.requiresAcknowledgement) h += `<button class="warn" data-act="orig" data-path="/"><b>Dagsverket må kvitteres${delt ? ' (' + esc(dayLabel(x.p.date)) + ')' : ''}</b><span class="grow"></span>Åpne TOPAS</button>`;
      if (x.p.note) h += `<div class="ev">${esc(x.p.note)}</div>`;
    }
    if (!parts.some((x) => x.tasks.length)) return h + `<div class="empty">${S.loading ? 'Henter …' : 'Ingen oppgaver denne dagen.'}</div>`;
    // Snarvei til vognopptakene for dagens tog på SharePoint (åpnes med SharePoint-snarveien)
    h += voLink(parts[0]);
    parts.forEach((x, n) => {
      if (delt) {
        const d0 = x.duties[0], a = x.tasks[0];
        const st = n === 0 ? d0.startTime : (a ? a.startTime : d0.startTime);
        h += `<div class="delthdr${n ? ' del2' : ''}"><div class="dh-tid">${hm(st)}</div><div class="grow"><b>Dagsverk ${esc(x.duties.map((d) => d.dutyId).join(', '))}${n === 1 ? ' – retur' : ''}</b><span>${esc(dayLabel(x.p.date))} · start ${esc(shortName((a && (a.startStationName || a.startStation)) || d0.startStationName))}</span></div></div>`;
        if (n > 0) h += voLink(x);
      }
      if (!delt) h += '<div class="sechdr">Oppgaver</div>';
      h += renderTaskList(x.p, x.tasks);
    });
    h += `<div class="xs dim oppdatert">Oppdatert ${hm(new Date(S.planAt).toISOString())}</div>`;
    return h;
  }

  function leftTxt(ms) {
    const m = Math.max(0, Math.ceil(ms / 60000));
    return m < 60 ? `${m} min igjen` : `${Math.floor(m / 60)} t ${m % 60} min igjen`;
  }

  // «I rute til stammen»-skjemaet: 40 min før avgang med første tog fra Alnabru i økta
  const SKJEMA_KEY = 'jobb-skjema';
  const skjemaDone = (() => { try { return JSON.parse(localStorage.getItem(SKJEMA_KEY) || '{}'); } catch (e) { return {}; } })();
  const saveSkjema = () => { try { localStorage.setItem(SKJEMA_KEY, JSON.stringify(skjemaDone)); } catch (e) { /* privat modus */ } };
  // Svar fra appen: sender / sendt / feil
  window.__jobbSkjemaStatus = (key, st) => { skjemaDone[key] = st; saveSkjema(); if (host) render(); };
  function needsSkjema(t) {
    if (t.type !== 'DRIVING.TRAIN') return false;
    const fromAln = /alnabru/i.test(t.startStationName || '') || /^aln/i.test(t.startStation || '');
    if (!fromAln) return false;
    const b = blockOf(t.startTime);
    if (!b) return false;
    const first = allDrives().find((x) => new Date(x.t.startTime) >= b.st && new Date(x.t.startTime) <= b.en);
    return !!first && first.t.startTime === t.startTime;
  }
  const skjemaState = (key) => {
    const v = skjemaDone[key];
    if (typeof v === 'string') return { svar: v, status: 'aapnet' };
    if (v && v.status === 'sender' && Date.now() - (v.at || 0) > 120e3) return { ...v, status: 'feil', msg: 'Sendingen ble avbrutt – åpne skjemaet og sjekk' };
    return v || null;
  };
  function skjemaInfo(p, t) {
    const tog = trainNo(t.display), dato = isoDate(p.date), key = tog + '|' + dato;
    const at = new Date(new Date(t.startTime).getTime() - 40 * 60e3);
    const st = skjemaState(key);
    let sub = 'Var loket på stammen 40 min før avgang?', cls = '';
    if (st && st.status === 'sender') { sub = 'Sender skjemaet …'; cls = ' sending'; }
    else if (st && st.status === 'sendt') { sub = `✓ Sendt kl. ${esc(st.tid || '')}: ${esc(st.msg || (st.svar === 'ja' ? 'Ja' : 'Nei'))}`; cls = ' done'; }
    else if (st && st.status === 'feil') { sub = `✗ Ikke sendt: ${esc(st.msg || '')}`; cls = ' err'; }
    else if (st) sub = `Åpnet med «${st.svar === 'ja' ? 'Ja' : 'Nei'}» – husk å trykke Send`;
    const t0 = now(), due = !(st && st.status === 'sendt') && t0 >= at.getTime() - 30 * 60e3 && t0 < new Date(t.startTime).getTime() + 30 * 60e3;
    const btns = st && st.status === 'sender' ? '<span class="pill">…</span>'
      : st && st.status === 'feil' ? `<div class="sk-btns"><button data-act="skjema" data-v="${esc(st.svar)}" data-aapne="1" data-tog="${esc(tog)}" data-dato="${esc(dato)}">Åpne</button></div>`
      : `<div class="sk-btns"><button data-act="skjema" data-v="ja" data-tog="${esc(tog)}" data-dato="${esc(dato)}">Ja</button><button data-act="skjema" data-v="nei" data-tog="${esc(tog)}" data-dato="${esc(dato)}">Nei</button></div>`;
    return { tog, at, due, html: `<div class="task skjema${due ? ' due' : ''}${cls}"><div class="t-time"><b>${hm(at.toISOString())}</b><span>skjema</span></div>
      <div class="t-main"><b>Lok til stamme – ${esc(tog)}</b><span class="sk-sub">${sub}</span></div>${btns}</div>` };
  }
  function skjemaRow(p, t) {
    if (!APP) return '';
    return `<li>${skjemaInfo(p, t).html}</li>`;
  }
  // Øverst på Dagsverk når det er tid for skjemaet (30 min før til 30 min etter avgang), så du slipper å lete
  function skjemaBanner() {
    if (!APP) return '';
    for (const x of allDrives()) {
      if (!needsSkjema(x.t)) continue;
      const inf = skjemaInfo(x.p, x.t);
      if (inf.due || (skjemaState(inf.tog + '|' + isoDate(x.p.date)) || {}).status === 'sender') return `<div class="skban">${inf.html}</div>`;
    }
    return '';
  }


  // Koder og telefonnumre for stedet (lagt inn av deg i appen, lagret i nøkkelringen på telefonen)
  window.__jobbSetSteder = (list) => { S.steder = Array.isArray(list) ? list : []; if (host) render(); };
  const stedNorm = (x) => String(x || '').toLowerCase().replace(/[^a-zæøå]/g, '');
  function stedFor(name) {
    const n = stedNorm(name);
    if (!n) return null;
    return (S.steder || []).find((s) => { const m = stedNorm(s.navn); return m && (n === m || n.startsWith(m)); }) || null;
  }
  function stedInfo(name) {
    if (!APP) return '';
    const st = stedFor(name);
    if (!st) return '';
    const felt = st.felt || [];
    if (!felt.length) return `<li><button class="stedlegg" data-act="steder" data-v="${esc(st.navn)}">Legg inn koder og telefonnumre for ${esc(st.navn)} ›</button></li>`;
    const koder = felt.filter((f) => f.type !== 'tlf').map((f) => `<span class="sk"><span>${esc(f.navn)}</span><b>${esc(f.verdi)}</b></span>`).join('');
    const tlf = felt.filter((f) => f.type === 'tlf').map((f) => `<a class="tk sm" href="${esc(telHref(f.verdi))}">☎ ${esc(f.navn)}</a>`).join('');
    return `<li><div class="stedinfo"><div class="sted-top"><b class="grow">${esc(st.navn)}</b><button class="tk sm" data-act="steder" data-v="${esc(st.navn)}" aria-label="Endre koder og telefonnumre for ${esc(st.navn)}">Endre</button></div>
      ${koder ? `<div class="sted-koder">${koder}</div>` : ''}${tlf ? `<div class="sted-tlf">${tlf}</div>` : ''}</div></li>`;
  }

  // Lenke til vognopptakene for togene i en del av dagsverket, med det appen har funnet
  function voLink(part) {
    const ids = [...new Set(part.tasks.filter((t) => t.type === 'DRIVING.TRAIN').map((t) => trainNo(t.display)).filter(Boolean))];
    if (!ids.length) return '';
    const url = SP_URL() + '#fd-tog=' + ids.join(',') + '&dato=' + isoDate(part.p.date);
    const txt = ids.map((id) => {
      const inf = S.info[id] || {}, v = inf.vogn;
      if (!v) return APP ? `${id} – ${inf.vognStatus ? 'ikke lagt ut ennå' : 'ser etter …'}` : id;
      return `${id} · ${v.lengde != null ? v.lengde + ' m' : '–'} · ${v.vekt != null ? v.vekt + ' t' : '–'}${inf.vognNy ? ` · nytt opptak ${inf.vognNy}` : ''}`;
    }).join(' / ');
    return `<a class="vo-link" href="${esc(url)}" target="_blank" rel="noopener"><b>Vognopptak</b><span>${esc(txt)}</span><span aria-hidden="true">›</span></a>`;
  }

  // Merker fra FIDO per stasjon (K+, ubetjent, kunngjøringer), slått på i Innstillinger
  window.__jobbSetFido = (o) => { S.fido = o || null; if (host) render(); };
  function fidoMarks(trainId, date, stopName) {
    const f = S.fido;
    if (!f || !f.stasjoner || String(f.tog) !== String(trainNo(trainId)) || (f.dato && date && f.dato !== date)) return '';
    const n = stedNorm(stopName);
    const st = f.stasjoner.find((x) => { const m = stedNorm(x.navn); return m && n && (m === n || m.startsWith(n) || n.startsWith(m)); });
    if (!st) return '';
    const v = f.vis || {};
    let h = '';
    if (v.k && st.kpluss) h += '<span class="fm">K+</span>';
    if (v.u && st.ubetjent) h += '<span class="fm" aria-label="Ubetjent">△</span>';
    if (v.kg && st.kunngj) h += `<span class="fm fm-k" aria-label="${st.kunngj} kunngjøringer">⚠︎${st.kunngj}</span>`;
    return h;
  }

  function renderTaskList(p, tasks) {
    if (!tasks.length) return '<div class="empty">Ingen oppgaver.</div>';
    let h = '';
    const folk = colleagues(p);
    const t0 = now();
    let curIdx = -1;
    const today = isToday(p);
    if (today || tasks.some((t) => taskOngoing(t, p, t0))) {
      curIdx = tasks.findIndex((t) => taskOngoing(t, p, t0));
      if (curIdx < 0) curIdx = tasks.findIndex((t) => new Date(t.startTime).getTime() + shiftFor(t, p) > t0);
    }
    const stedSett = new Set();
    const stedOnce = (name) => { const st = stedFor(name); if (!st || stedSett.has(st.navn)) return ''; stedSett.add(st.navn); return stedInfo(name); };
    h += '<ol class="list">' + tasks.map((t, ti) => {
      const sh = t.type === 'DRIVING.TRAIN' ? 0 : shiftFor(t, p);
      const st = new Date(t.startTime).getTime() + sh;
      const et = t.type === 'DRIVING.TRAIN' ? effEnd(t, isoDate(p.date)) : new Date(t.endTime).getTime() + sh;
      const isNow = t0 >= st && t0 < et;
      const done = t0 >= et;
      const drive = t.type === 'DRIVING.TRAIN';
      let live = '';
      if (drive) {
        const c = S.trains[trainNo(t.display) + '|' + isoDate(p.date)];
        const ts = c && trainStatus(c.data);
        if (ts && ts.started && !ts.finished) {
          const cls = ts.delay > 0 ? 'late' : 'early';
          live = `<div class="live"><b class="${cls}">${ts.delay === 0 ? 'i rute' : fmtDelay(ts.delay) + ' min'}</b><span>ved ${esc(ts.pos)}</span></div>`;
        }
      }
      const cls = ['task', drive ? 'drive' : '', isNow ? 'now' : '', done && !isNow ? 'done' : ''].join(' ');
      const attrs = drive ? `data-act="train" data-id="${esc(trainNo(t.display))}" data-date="${esc(isoDate(p.date))}"` : '';
      const mine = drive ? folk.filter((c) => c.train === trainNo(t.display)) : [];
      const before = mine.filter((c) => c.kind === 'before').map((c) => personLine(`Du tar over fra ${PERSON} på ${esc(c.legStart || '')}`, c)).join('');
      const after = mine.filter((c) => c.kind !== 'before').map((c) => c.kind === 'after'
        ? personLine(`${PERSON} tar over etter deg på ${esc(c.legEnd || '')}`, c)
        : personLine(`${PERSON}${c.role2 ? ' (' + esc(roleName(c.role2)) + ')' : ''} er også på toget`, c)).join('');
      const stedFør = ti === 0 ? stedOnce(t.startStationName || t.startStation) : '';
      return stedFør + (needsSkjema(t) ? skjemaRow(p, t) : '') + before + `<li ${ti === curIdx && ti > 2 ? 'data-cur="1"' : ''}><button class="${cls}" ${attrs}>
        <div class="t-time"><b>${hm(t.startTime)}</b><span>${hm(t.endTime)}</span></div>
        <div class="t-main"><b class="${drive ? '' : 'light'}">${esc(taskTitle(t))}</b><span>${esc(taskSub(t))}</span></div>
        ${live}${isNow ? `<span class="pill">NÅ · ${leftTxt(et - t0)}</span>` : drive ? '<span class="mut" aria-hidden="true">›</span>' : ''}</button></li>` + after + stedOnce(t.endStationName || t.endStation);
    }).join('') + '</ol>';
    // kollegaer som ikke hører til et av dine tog
    const loose = folk.filter((c) => !tasks.some((t) => t.type === 'DRIVING.TRAIN' && trainNo(t.display) === c.train));
    if (loose.length) h += '<ol class="list">' + loose.map((c) => personLine(`${PERSON} – ${esc(c.rel)}`, c)).join('') + '</ol>';
    return h;
  }

  function myLegFor(id) {
    const p = S.plan && S.plan.curr;
    for (const k of ['curr', 'next', 'prev']) {
      const t = tasksOf(S.plan && S.plan[k]).find((x) => x.type === 'DRIVING.TRAIN' && trainNo(x.display) === id);
      if (t) return t;
    }
    return null;
  }

  // Lok (fra vendingsliste, lokparkering og GTPS) og vognopptak med ATC-verdier – fylles av appen
  function infoCard(d) {
    const inf = S.info[String(d.trainId)] || {};
    let h = '<section class="info">';
    if (inf.lok) {
      const l = inf.lok;
      h += `<div class="irow"><span class="ilab">Lok</span><span class="grow"><b>${esc(l.tekst || '')}</b>${l.sted ? `<div class="xs mut" style="white-space:pre-line">${esc(l.sted)}</div>` : ''}${l.kilde ? `<div class="xs dim">${esc(l.kilde)}</div>` : ''}</span>${l.kart ? `<button class="tk sm" data-act="kart" data-v="${esc(l.kart)}">Kart</button>` : ''}</div>`;
      h += lokMeta(inf);
    } else if (APP) {
      h += `<div class="irow"><span class="ilab">Lok</span><span class="grow mut sm">${esc(inf.lokStatus || 'Leter i vendingslista …')}</span></div>`;
      if (inf.lokStatus) h += lokMeta(inf);
    }
    const v = inf.vogn;
    if (v) {
      const a = atc(v) || {};
      h += `<div class="irow"><span class="ilab">Tog</span><span class="grow"><b>${v.lengde ? v.lengde + ' m' : '–'} · ${v.vekt ? v.vekt + ' t' : '–'}</b>
        <div class="xs mut">Brems ${v.bremseprosent ? v.bremseprosent + ' %' : '–'} ${esc(v.bremsegruppe || '')} · sth ${v.sth || '–'}${v.loktype ? ' · ' + esc(v.loktype) : ''}</div></span></div>
        <div class="atc"><div><span>Sth</span><b>${a.sth || '–'}</b></div><div><span>Lengde</span><b>${a.lengde || '–'}</b></div><div><span>T</span><b>${a.t || '–'}</b></div><div><span>R</span><b>${a.r || (a.rLav ? '&lt;30 %' : '–')}</b></div></div>
        <div class="xs dim" style="padding:2px 2px 0">ATC-verdier for bremsegruppe ${a.gruppe === 'G' ? 'G' : 'P-R'} fra vognopptaket${v.laget ? ' (laget ' + esc(v.laget) + ')' : ''}. Kontroller mot vognopptaket.</div>`;
    } else if (APP) {
      h += `<div class="irow"><span class="ilab">Tog</span><span class="grow mut sm">${esc(inf.vognStatus || 'Vognopptaket er ikke klart ennå')}</span></div>`;
    }
    h += `<button class="atcbtn" data-act="atc">${S.showAtc ? 'Skjul ATC-tabell' : 'ATC-tabell'}</button>${S.showAtc ? atcTable() : ''}</section>`;
    return (inf.lok || v || APP) ? h : '';
  }

  // Arbeidsøkter: oppgaver med under 3 t mellomrom hører sammen. Et delt dagsverk (f.eks. ut
  // til KRS, hvile, og retur neste dag) blir da to økter. Lange oppgaver som ikke er kjøring (hvile/overnatting) teller ikke.
  function workBlocks() {
    const iv = [], seen = new Set();
    for (const k of ['prev', 'curr', 'next']) {
      const p = S.plan && S.plan[k];
      for (const d of (p && p.dutyAggregates) || []) {
        const key = d.dutyId + '|' + d.startTime;
        if (seen.has(key)) continue;
        seen.add(key);
        const ts = (d.taskAggregates || []).filter((t) => t.type === 'DRIVING.TRAIN' || new Date(t.endTime) - new Date(t.startTime) < 3 * 3600e3)
          .map((t) => ({ st: new Date(t.startTime), en: new Date(t.endTime) })).sort((a, b) => a.st - b.st);
        const ds = new Date(d.startTime), de = new Date(d.endTime);
        if (!ts.length) { iv.push({ st: ds, en: de, duty: d.dutyId, from: shortName(d.startStationName) }); continue; }
        ts[0].st = ds < ts[0].st ? ds : ts[0].st;   // oppmøtet hører til første økt
        ts[0].duty = d.dutyId; ts[0].from = shortName(d.startStationName);
        if (de - ts[ts.length - 1].en < 3 * 3600e3 && de > ts[ts.length - 1].en) ts[ts.length - 1].en = de;
        iv.push(...ts.map((t) => ({ ...t, duty: d.dutyId })));
      }
    }
    iv.sort((a, b) => a.st - b.st);
    const blocks = [];
    for (const x of iv) {
      const b = blocks[blocks.length - 1];
      if (b && x.st - b.en < 3 * 3600e3) { if (x.en > b.en) b.en = x.en; }
      else blocks.push({ st: x.st, en: x.en, duty: x.duty, from: x.from || '' });
    }
    return blocks;
  }
  function blockOf(iso) {
    const t = new Date(iso);
    return workBlocks().find((b) => b.st <= t && t <= b.en) || null;
  }
  // Dagsverk-siden: hvilket lok du skal ha til neste tog, og hvor det står
  let lokBannerShown = false;
  function lokBanner() {
    const t = pickTrain();
    const inf = t && S.info[t.id];
    const l = inf && inf.lok;
    if (!l && !(inf && inf.lokStatus)) return '';
    const main = l ? `<b>${esc(t.id)}: ${esc(l.tekst)}</b>${l.sted ? `<div class="xs" style="white-space:pre-line">${esc(l.sted)}</div>` : ''}`
                   : `<b>${esc(t.id)}: lok ikke funnet</b><div class="xs">${esc(inf.lokStatus)}</div>`;
    const lest = APP ? (inf.lokHenter ? ' · henter …' : inf.lokHentet ? ` · lest ${esc(inf.lokHentet)}` : '') : '';
    lokBannerShown = true;
    const chips = skiftParts().chips;
    return `<div class="lokwrap"><button class="lokban" data-act="train" data-id="${esc(t.id)}" data-date="${esc(t.date)}"><span class="grow">${main.replace(/<\/div>$/, lest + '</div>')}</span>›</button>${APP ? `<button class="lokre" data-act="lokrefresh" ${inf.lokHenter ? 'disabled' : ''} aria-label="Hent lokparkering på nytt">↻</button>` : ''}${chips}</div>`;
  }
  // Skifting og parkering: to svarte bokser (lok og stamme) med knapp for å ringe teamleder.
  // Start: lokets spor er forhåndsutfylt fra lokparkering. Slutt (siste tog hjem til Alnabru):
  // parkeringen fra lokparkering, med tydelig beskjed om den er funnet og når.
  // Boksen kan minimeres og tas fram igjen. Nummeret til teamleder lagres bare på telefonen.
  const LOK_SPOR = ['R52', 'R53', 'R54', 'R55'];
  const STAMME_SPOR = ['R31', 'R32', 'R42', 'R43', 'R44', 'R45'];
  const TL_KEY = 'jobb-teamleder';
  const getTL = () => { try { return localStorage.getItem(TL_KEY) || ''; } catch (e) { return ''; } };
  const isAln = (t) => /alnabru/i.test(t.endStationName || '') || /^aln/i.test(t.endStation || '');
  const drv = (x) => ({ id: trainNo(x.t.display), date: isoDate(x.p.date), st: new Date(x.t.startTime), en: new Date(x.t.endTime), task: x.t });

  function skiftTargets() {
    const t0 = now(), bl = workBlocks(), drives = allDrives().map(drv);
    const inBlock = (b) => drives.filter((d) => d.st >= b.st && d.st <= b.en);
    const out = {};
    // start: første tog i økta du er på eller skal på (innen 24 t), til 30 min etter avgang
    const bs = bl.find((b) => b.en > t0 && b.st - t0 < 24 * 3600e3);
    const f = bs && inBlock(bs)[0];
    const fromAln = (t) => /alnabru/i.test(t.startStationName || '') || /^aln/i.test(t.startStation || '');
    if (f && fromAln(f.task) && t0 < f.st.getTime() + 30 * 60e3) out.start = f;
    // slutt: siste tog i økta (nå eller ferdig for under 2 t siden) som ender på Alnabru
    const be = bl.find((b) => b.st <= t0 && t0 < b.en.getTime() + 2 * 3600e3);
    const ds = be ? inBlock(be) : [];
    const l = ds[ds.length - 1];
    if (l && isAln(l.task) && t0 >= l.st && !(out.start && out.start.id === l.id)) out.park = l;
    return out;
  }
  function isParkTrain(id, startIso) {
    const bl = workBlocks(), st = new Date(startIso);
    const b = bl.find((x) => x.st <= st && st <= x.en);
    if (!b) return false;
    const ds = allDrives().map(drv).filter((d) => d.st >= b.st && d.st <= b.en);
    const l = ds[ds.length - 1];
    return !!l && l.id === id && l.st.getTime() === st.getTime() && isAln(l.task);
  }

  function skiftBox(kind, d) {
    const key = kind + '|' + d.id + '|' + d.date;
    const mine = skift[key] || {};
    const inf = S.info[d.id] || {};
    const l = inf.lok;
    let auto = '', note = '';
    if (kind === 'start') {
      auto = l && l.sted ? (l.sted.match(/R5[2-5]/) || [])[0] || '' : '';
    } else {
      auto = (l && l.park) || '';
      note = auto ? `<div class="sref-note ok">✓ Funnet i lokparkering kl. ${esc(inf.parkTid || inf.lokHentet || '')}: ${esc(l.parkDetaljer || (l.parkStatus === 'står der' ? 'loket står på ' + auto : 'planlagt ' + auto))}</div>`
                  : `<div class="sref-note">Ikke funnet i lokparkering${inf.lokHentet ? ' (lest ' + esc(inf.lokHentet) + ')' : ''} – spør teamleder</div>`;
    }
    const lok = mine.lok || auto, stamme = mine.stamme || '';
    const title = kind === 'start' ? `Skifting ${esc(d.id)}` : `Parkering ${esc(d.id)}`;
    if (mine.min) {
      // Minimert: liten knapp på lok-linja over (se lokBanner)
      return { chip: `<button class="sref-chip" data-act="skiftmin" data-key="${esc(key)}" data-v="0" aria-label="Vis ${kind === 'start' ? 'skifting' : 'parkering'}: lok ${esc(lok || 'ikke valgt')}, stamme ${esc(stamme || 'ikke valgt')}">${kind === 'start' ? '⇄' : 'P'} ${esc(lok || '–')}/${esc(stamme || '–')}</button>` };
    }
    // Trykk på et felt: appen viser et ark med store knapper (lett å treffe i farta)
    const gspor = (v) => /^G-spor/.test(v || '');
    const box = (felt, label, val, opts) => gspor(val) ? `<button class="sref sref-g" data-act="sporvalg" data-key="${esc(key)}" data-felt="${felt}" data-opts="${opts.join(',')}" data-val="${esc(val)}" data-title="${esc(label)}" aria-label="${label}: G-spor. Trykk for å velge spor"><span class="sref-lab">${label}</span><span class="sref-val">🎉 G-spor 🥳</span></button>` : `<button class="sref" data-act="sporvalg" data-key="${esc(key)}" data-felt="${felt}" data-opts="${opts.join(',')}" data-val="${esc(val || '')}" data-title="${esc(label + ' – ' + (kind === 'start' ? 'skifting ' : 'parkering ') + d.id)}" aria-label="${label}: ${esc(val || 'ikke valgt')}. Trykk for å velge spor"><span class="sref-lab">${label}</span><span class="sref-val">${esc(val || 'Velg')}</span></button>`;
    const tl = getTL();
    const call = tl ? `<a class="sref-call" href="${esc(telHref(tl))}">Ring teamleder</a>`
                    : `<span class="sref-tl"><input type="tel" inputmode="tel" placeholder="Teamleders nr." data-tlinp="1" aria-label="Teamleders telefonnummer"><button class="tk sm" data-act="tlsave">Lagre</button></span>`;
    return `<section class="sref-wrap"><div class="sref-top"><b class="grow">${title}</b>${call}
      <button class="lokre" data-act="lokrefresh" data-id="${esc(d.id)}" data-date="${esc(d.date)}" ${inf.lokHenter ? 'disabled' : ''} aria-label="Les lokparkering på nytt">↻</button>
      <button class="lokre" data-act="skiftmin" data-key="${esc(key)}" data-v="1" aria-label="Minimer">⌃</button></div>
      ${note}<div class="srefs">${box('lok', 'Lok', lok, LOK_SPOR)}${box('stamme', 'Stamme', stamme, kind === 'park' ? ['totrinn'] : STAMME_SPOR)}</div></section>`;
  }
  // Skifting (start) står øverst i Dagsverk. Parkering (når du er ferdig for dagen) står nederst.
  function skiftParts() {
    if (!APP) return { boxes: '', chips: '', park: '' };
    const tg = skiftTargets();
    const start = tg.start && skiftBox('start', tg.start), park = tg.park && skiftBox('park', tg.park);
    const all = [park, start].filter(Boolean);
    return {
      boxes: typeof start === 'string' ? start : '',
      park: typeof park === 'string' ? park : '',
      chips: all.filter((x) => x.chip).map((x) => x.chip).join(''),
    };
  }
  function skiftRef() {
    const sp = skiftParts();
    // har lokBanner ikke vist knappene (ingen lokboks), vis dem på egen linje
    return (lokBannerShown ? '' : (sp.chips ? `<div class="chiprow">${sp.chips}</div>` : '')) + sp.boxes;
  }

  // «Oppdatert 19:42» og knapp for å lese lokparkering på nytt
  function lokMeta(inf) {
    if (!APP || !inf) return '';
    const txt = inf.lokHenter ? 'Henter lokparkering …' : inf.lokHentet ? `Lokparkering lest ${esc(inf.lokHentet)}` : '';
    return `<div class="lokmeta"><span class="grow">${txt}</span><button class="tk sm" data-act="lokrefresh" ${inf.lokHenter ? 'disabled' : ''} aria-label="Hent lokparkering på nytt">↻ Hent på nytt</button></div>`;
  }

  // Resten av dagsverket etter dette toget
  function restOfDuty(leg) {
    if (!leg) return '';
    let plan = null;
    for (const k of ['prev', 'curr', 'next']) if (tasksOf(S.plan && S.plan[k]).includes(leg)) plan = S.plan[k];
    const rest = tasksOf(plan).filter((t) => new Date(t.startTime) >= new Date(leg.endTime) && t !== leg);
    if (!rest.length) return '<div class="xs dim" style="padding:4px 6px 16px">Ingen flere oppgaver i dagsverket etter dette toget.</div>';
    return `<section class="rest"><div class="xs dim" style="padding:0 2px 4px;font-weight:600;text-transform:uppercase;letter-spacing:.04em">Resten av dagsverket</div>` +
      rest.map((t) => {
        const drive = t.type === 'DRIVING.TRAIN';
        const inner = `<span class="rt">${hm(t.startTime)}–${hm(t.endTime)}</span><span class="grow">${esc(taskTitle(t))}</span>`;
        return drive ? `<button class="rrow" data-act="train" data-id="${esc(trainNo(t.display))}" data-date="${esc(isoDate(plan.date))}">${inner}<span class="mut">›</span></button>` : `<div class="rrow">${inner}</div>`;
      }).join('') + '</section>';
  }

  function renderTrafikk(d) {
    const t = S.traffic[S.train.id + '|' + S.train.date];
    if (!t) return '<div class="empty">Henter trafikk …</div>';
    const stops = (t.data && t.data.stopsWithMeetingTrains) || [];
    if (!stops.length) return '<div class="empty">Ingen trafikkdata for toget.</div>';
    const own = String(d.trainId);
    const chip = (m) => {
      const me = String(m.trainId) === own;
      const dl = m.delay == null ? '' : m.delay > 0 ? `<b class="late">+${m.delay}</b>` : m.delay < 0 ? `<b class="early">${m.delay}</b>` : '<b class="dim">0</b>';
      return `<button class="mt${me ? ' me' : ''}${m.direction === 'OPPOSITE' ? ' mot' : ''}" data-act="train" data-id="${esc(m.trainId)}" data-date="${esc(isoDate(m.nominalDate))}"${me ? ' data-cur' : ''}>` +
        `<span class="pil">${m.direction === 'OPPOSITE' ? '▲' : '▼'}</span>${esc(m.trainId)} ${dl}${m.track ? ` <span class="dim">(${esc(m.track)})</span>` : ''}</button>`;
    };
    const gap = (list) => list.length ? `<div class="tr-gap">${list.map(chip).join('')}</div>` : '';
    let h = '<div class="trafikk">';
    for (const st of stops) {
      const ms = st.meetingTrains || [];
      const at = ms.filter((m) => m.position === 'AT_STOP');
      h += gap(ms.filter((m) => m.position === 'BEFORE_RELATIVE_TO_SELECTED_ROUTE'));
      h += `<div class="tr-st${st.justPassingThrough ? ' pass' : ''}${at.some((m) => String(m.trainId) === own) ? ' here' : ''}"><span class="tr-nm">${esc(shortName(st.stopName))}</span><span class="tr-ch">${at.map(chip).join('')}</span></div>`;
      h += gap(ms.filter((m) => m.position === 'AFTER_RELATIVE_TO_SELECTED_ROUTE'));
    }
    return h + '</div><div class="xs dim" style="padding:8px 4px">▼ samme retning · ▲ motgående · (spor) · trykk et tog for sanntid</div>';
  }

  function renderTog() {
    if (!S.train) return `<div class="hdr"><h1>Tog</h1></div><div class="empty">Ingen tog valgt. Trykk på en kjøreoppgave i dagsverket.</div>`;
    const c = S.trains[S.train.id + '|' + S.train.date];
    const d = c && c.data;
    let h = APP ? '<div class="hdr">' : `<div class="hdr"><button class="iconbtn" data-act="tab" data-v="dag" aria-label="Tilbake">${ICON_BACK}</button>`;
    if (!d) return h + `<div class="grow"><h1>${esc(S.train.id)}</h1></div></div>` + (S.err ? `<div class="err">${esc(S.err)}</div>` : '<div class="empty">Henter …</div>');
    const ts = trainStatus(d);
    const stops = d.stops || [];
    const leg = myLegFor(S.train.id);
    const dcls = d.delayInMinutes > 0 ? 'late' : 'early';
    h += `<div class="grow"><div style="display:flex;align-items:baseline;gap:8px"><h1>${esc(d.trainId)}</h1>
      ${d.trainCompany ? `<span class="badge">${esc(d.trainCompany)}</span>` : ''}
      <span class="sm mut" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(shortName(stops[0] && stops[0].stopName))} → ${esc(shortName(stops[stops.length - 1] && stops[stops.length - 1].stopName))}</span></div>
      <div class="xs mut">${ts.finished ? 'Framme' : ts.started ? 'Ved ' + esc(ts.pos) : 'Ikke startet'}${leg ? ` · du kjører ${esc(shortName(leg.startStationName))} ${hm(leg.startTime)} → ${esc(shortName(leg.endStationName))}` : ''}</div></div>
      <div style="text-align:right;line-height:1.1"><div class="${dcls}" style="font-size:20px;font-weight:700">${d.cancelled === 'Y' ? 'Innst.' : fmtDelay(d.delayInMinutes)}</div><div class="xs dim">min</div></div></div>`;
    // FIDO for dette toget, og meny med TOPAS' andre togsider
    const [yy, mm, dd] = S.train.date.split('-');
    const fidoUrl = `https://fido.banenor.no/Rolle/Rute/${dd}.${mm}.${yy}/${encodeURIComponent(trainNo(d.trainId) || S.train.id)}`;
    h += `<div class="togknapper"><a class="tk tk-fido" href="${esc(fidoUrl)}" target="_blank" rel="noopener">FIDO for ${esc(d.trainId)}</a>
      <button class="tk" data-act="togmeny" aria-expanded="${S.togMeny ? 'true' : 'false'}">Mer ${S.togMeny ? '▴' : '▾'}</button></div>`;
    if (S.togMeny) {
      const nominal = new Date(S.train.date + 'T00:00:00').toISOString();
      const hash = '#trainId=' + encodeURIComponent(d.trainId) + '&nominalDate=' + encodeURIComponent(nominal);
      const sider = [['Sanntid (TOPAS)', '/train-info/realtime/timetable'], ['APC', '/train-info/realtime/apc'], ['Hendelser', '/train-info/events'], ['Kjøretøy', '/train-info/rollingstock'], ['Personell', '/train-info/personnel']];
      h += `<div class="togmeny">${sider.map(([t, path]) => `<button class="tk" data-act="orig" data-path="${esc(path + hash)}">${esc(t)}</button>`).join('')}</div>`;
    }
    h += `<div class="tseg">${[['sanntid', 'Sanntid'], ['trafikk', 'Trafikk']].map(([v, t]) => `<button data-act="togfane" data-v="${v}"${S.togFane === v ? ' class="on"' : ''}>${t}</button>`).join('')}</div>`;
    if (S.err) h += `<div class="err">${esc(S.err)}</div>`;
    if (S.togFane === 'trafikk') return h + renderTrafikk(d);
    // driftsmeldinger for toget
    const evs = ((S.events && S.events.operationalInformationEvents) || []).filter((e) => (e.affectedTrains || []).some((t) => String(t.trainId) === String(d.trainId) && isoDate(t.nominalDate) === S.train.date));
    for (const e of evs) {
      const txt = (e.texts && e.texts.nB && (e.texts.nB.driver || e.texts.nB.conductor)) || '';
      if (txt) h += `<div class="ev">${esc(txt)}</div>`;
    }
    h += infoCard(d);
    h += `<div class="cols"><span style="width:8px"></span><span class="grow">Stasjon</span><span style="width:22px;text-align:right">Sp</span><span style="width:42px;text-align:right">Plan</span><span style="width:42px;text-align:right">Fakt.</span><span style="width:28px;text-align:right">Avv</span></div><ol class="list" style="gap:0;padding-top:2px">`;
    const ar = arrangeStops(stops);
    if (ar.rerouted) {
      h = h.replace('<div class="cols">', `<div class="ev">Toget har kjørt en annen vei enn planlagt. Stasjonene er sortert etter faktisk tid, ikke slik TOPAS viser dem.${ar.skipped.length ? ` Ikke kjørt forbi: ${esc(ar.skipped.map((x) => shortName(x.stopName)).join(', '))}.` : ''}</div><div class="cols">`);
    }
    const curPos = ar.list.findIndex((x) => x.i === ts.last);
    const gw = S.prognose !== 'topas' ? greenWave(stops, ar, curPos) : new Map();
    if (curPos >= 0 && !ts.finished && stops.length) {
      const endS = ar.list[ar.list.length - 1];
      const g = gw.get(endS.i);
      const back = [...gw.entries()].find(([, v]) => v.dv <= 0);
      const backStop = back && stops[back[0]];
      const prog = S.prognose !== 'topas'
        ? `${g ? `Framme ${esc(shortName(endS.s.stopName))} ca. ${hm(new Date(g.arr).toISOString())} (${fmtDelay(Math.round((g.arr - new Date(endS.s.scheduledArrivalTime || endS.s.scheduledDepartureTime).getTime()) / 60e3))})` : ''}${backStop && (ts.delay || 0) > 0 ? ` · i rute igjen ved ${esc(shortName(backStop.stopName))}` : ''}`
        : 'TOPAS sin beregning';
      h = h.replace('<div class="cols">', `<div class="progbar"><div class="chips">${[['gronn', 'Grønn bølge'], ['topas', 'TOPAS']].map(([k, l]) => `<button data-act="prognose" data-v="${k}" class="${(S.prognose || 'gronn') === k ? 'on' : ''}">${l}</button>`).join('')}</div><div class="xs mut">${prog}</div></div><div class="cols">`);
    }
    ar.list.forEach(({ s, i }, pos) => {
      const passed = pos < curPos, cur = pos === curPos && !ts.finished;
      const you = leg && (s.stopId === leg.startStation || s.stopId === leg.endStation);
      const plan = s.scheduledDepartureTime || s.scheduledArrivalTime;
      const actIso = s.actualDepartureTime || s.actualArrivalTime;
      const estIso = s.estimatedDepartureTime || s.estimatedArrivalTime;
      const gvAll = gw.get(i);
      const gv = !actIso || (gvAll && gvAll.cur) ? gvAll : null;
      const act = gv ? hm(new Date(gv.stop ? gv.dep : gv.arr).toISOString()) : actIso ? hm(actIso) : estIso ? hm(estIso) : '';
      const dv = s.departureDelay ?? s.arrivalDelay;
      const trackChanged = s.actualTrack && s.scheduledTrack && s.actualTrack !== s.scheduledTrack;
      // Ankomst og opphold (kryssing o.l.): vises når toget står minst 1 min
      const sArrIso = s.scheduledArrivalTime, sDepIso = s.scheduledDepartureTime;
      const dwell = sArrIso && sDepIso ? Math.round((new Date(sDepIso) - new Date(sArrIso)) / 60e3) : 0;
      const hasDwell = dwell >= 1;
      const arrAct = s.actualArrivalTime ? hm(s.actualArrivalTime) : gv ? hm(new Date(gv.arr).toISOString()) : s.estimatedArrivalTime ? hm(s.estimatedArrivalTime) : '';
      // Avvik ved ankomst der toget står (f.eks. +5 inn til kryssingen, så i rute ut igjen)
      const arrMs = s.actualArrivalTime ? new Date(s.actualArrivalTime).getTime() : gvAll ? gvAll.arr : s.estimatedArrivalTime ? new Date(s.estimatedArrivalTime).getTime() : null;
      const arrDv = hasDwell && arrMs != null && sArrIso ? Math.round((arrMs - new Date(sArrIso).getTime()) / 60e3) : null;
      const arrDvTxt = arrDv != null ? `<small class="c-arr ${arrDv > 0 ? 'late' : 'early'}" style="${s.actualArrivalTime ? 'font-style:normal' : ''}">${fmtDelay(arrDv)}</small>` : '';
      const cls = ['stop', passed ? 'pass' : '', cur ? 'cur' : '', you && !cur ? 'you' : '', hasDwell ? 'dwell' : ''].join(' ');
      const dot = cur ? 'var(--acc)' : you ? 'var(--youtx)' : passed ? 'var(--line)' : 'transparent';
      const stopping = !s.justPassingThrough;
      let name = shortName(s.stopName);
      const takeover = leg && s.stopId === leg.startStation;
      if (!takeover && leg && s.stopId === leg.endStation) name += ' · du går av';
      // Der du tar over: et lite symbol i stedet for tekst, og huskelinja «Nye togdata lagt inn»
      const tdKey = 'td|' + trainNo(d.trainId) + '|' + S.train.date;
      const tdDone = !!skift[tdKey];
      const tdIcon = takeover ? `<span class="fm" title="Du tar over her" aria-label="Du tar over her">▶</span>${tdDone ? '<span class="fm fm-ok" aria-label="Nye togdata lagt inn">✓ data</span>' : ''}` : '';
      h += `<li class="${cls}" ${cur ? 'data-cur="1"' : ''}><span class="dot" style="background:${dot}"></span>
        <span class="c-name" style="font-weight:${stopping ? 700 : 400}${s.cancelled === 'Y' ? ';text-decoration:line-through' : ''}">${esc(name)}${tdIcon}${fidoMarks(d.trainId, S.train.date, s.stopName)}${hasDwell ? `<small class="c-sub">${dwell} min opphold · ank. ${hm(sArrIso)}</small>` : ''}</span>
        <span class="c-sp" style="${trackChanged ? 'color:var(--late);font-weight:700' : ''}">${esc(s.actualTrack || s.plannedTrack || '')}</span>
        <span class="c-pl">${hasDwell ? `<small class="c-arr">${hm(sArrIso)}</small>` : ''}${hm(plan)}</span>
        <span class="c-ac" style="${actIso && !gv ? '' : 'font-style:italic;font-weight:400'}">${hasDwell ? `<small class="c-arr" style="${s.actualArrivalTime ? 'font-style:normal' : 'font-style:italic'}">${arrAct}</small>` : ''}${act}</span>
        <span class="c-dv ${(gv ? gv.dv : dv) > 0 ? 'late' : 'early'}" style="${gv ? 'font-style:italic;opacity:.8' : ''}">${arrDvTxt}${gv ? fmtDelay(gv.dv) : actIso ? fmtDelay(dv) : ''}</span></li>`;
      if (takeover && !tdDone && APP) {
        h += `<li class="tdrow"><button class="tdbtn" data-act="togdata" data-key="${esc(tdKey)}"><span class="tdbox" aria-hidden="true"></span>Nye togdata lagt inn</button></li>`;
      }
    });
    h += `</ol><div class="xs dim" style="padding:8px 6px">Fet = stopp · liten tid over = ankomst der toget står · kursiv = beregnet (${S.prognose === 'topas' ? 'TOPAS' : 'grønn bølge: kryssinger bortfaller, aldri før rutetid fra stopp'}) · rødt spor = sporendring · oppdatert ${hm(new Date(c.at).toISOString())}</div>`;
    h += restOfDuty(leg);
    return h;
  }

  function renderSirk() {
    let h = `<div class="hdr"><div class="grow"><h1>Sirkulærer</h1></div><span class="sm mut">${S.circs ? S.circs.length + ' publisert' : ''}</span></div>
      <button class="warn" data-act="orig" data-path="/resources/order-control"><b>Kvittering</b><span class="grow">gjøres i TOPAS</span>Åpne ›</button>
      <input class="search" type="search" placeholder="Søk: stasjon, bane eller nummer" value="${esc(S.circQ)}" data-inp="circQ" aria-label="Søk i sirkulærer">
      <div class="chips">${[['naa', 'Gjelder nå'], ['meg', 'Til meg'], ['fav', 'Favoritter'], ['alle', 'Alle']].map(([k, l]) => `<button data-act="cf" data-v="${k}" class="${S.circFilter === k ? 'on' : ''}">${l}</button>`).join('')}</div>`;
    if (S.err) h += `<div class="err">${esc(S.err)}</div>`;
    if (!S.circs) return h + '<div class="empty">Henter …</div>';
    const t0 = now(), q = S.circQ.trim().toLowerCase();
    let list = S.circs.filter((c) => {
      if (S.circFilter === 'naa' && !(new Date(c.validFrom) <= t0 && (!c.validTo || new Date(c.validTo).getTime() + 86400000 > t0))) return false;
      if (S.circFilter === 'meg' && !c.isRecipient) return false;
      if (S.circFilter === 'fav' && !c.isFavorite) return false;
      if (q && !(c.circularId + ' ' + c.title).toLowerCase().includes(q)) return false;
      return true;
    });
    list.sort((a, b) => new Date((b.publication && b.publication.publishedFrom) || b.validFrom) - new Date((a.publication && a.publication.publishedFrom) || a.validFrom));
    const shown = list.slice(0, 150);
    const d = (s) => (s ? new Date(s).toLocaleDateString('nb-NO', { day: '2-digit', month: '2-digit', year: '2-digit', timeZone: 'UTC' }) : '');
    h += '<ol class="list">' + shown.map((c) => {
      const lines = String(c.title || '').split(/\r?\n/).map((s) => s.trim()).filter(Boolean);
      // Titler kommer i STORE BOKSTAVER: gjør dem lesbare, men behold forkortelser og tognummer
      const ACR = /^\(?(SJN|TJN|ORV|FIDO|ETCS|STM|ERTMS|ATC|DSB|NSB|CN|GMB|OSLO S|S|V|DR)\)?[.,:]?$/;
      const SMALL = /^(i|og|på|til|av|for|fra|med|ved|om|en|et|kl\.?)$/;
      const fixWord = (w, title) => {
        if (/\d/.test(w) || ACR.test(w)) return w;
        const l = w.toLowerCase();
        return title && !SMALL.test(l) ? l.charAt(0).toUpperCase() + l.slice(1) : l;
      };
      const sentence = (s) => { const t = s.split(' ').map((w) => fixWord(w, false)).join(' '); return t.charAt(0).toUpperCase() + t.slice(1); };
      const titled = (s) => s.split(' ').map((w) => fixWord(w, true)).join(' ');
      const multi = lines.length > 1;
      const head = multi ? lines.slice(0, 2).map(titled).join(' · ') : sentence(lines[0] || '');
      const rest = lines.slice(2).map(sentence).join('. ');
      return `<li><button class="circ" data-act="circ" data-id="${esc(c.circularId)}"><div class="top"><span>${esc(c.circularId)}${c.isFavorite ? ' ★' : ''}</span><span>${d(c.validFrom)}–${d(c.validTo)}</span></div>
        <b>${esc(head)}</b>${rest ? `<span class="rest">${esc(rest)}</span>` : ''}</button></li>`;
    }).join('') + '</ol>';
    if (!list.length) h += '<div class="empty">Ingen treff.</div>';
    if (list.length > shown.length) h += `<div class="empty sm">Viser 150 av ${list.length}. Søk for å snevre inn.</div>`;
    return h;
  }

  // Snarveier du bruker ofte på jobb
  function renderLenker() {
    const p = S.plan && S.plan.curr;
    const d = new Date();
    const dd = String(d.getDate()).padStart(2, '0') + '.' + String(d.getMonth() + 1).padStart(2, '0') + '.' + d.getFullYear();
    const sp = SP_URL();
    const tog = [...new Set(tasksOf(p).filter((t) => t.type === 'DRIVING.TRAIN').map((t) => trainNo(t.display)).filter(Boolean))];
    const links = [
      { t: 'Vognopptak', s: tog.length ? 'Dine tog i dag: ' + tog.join(', ') : 'SharePoint', u: sp + '#fd-tog=' + tog.join(',') + '&dato=' + isoDate(p && p.date) },
      { t: 'Vendingsliste i dag', s: dd, u: sp + '/Delte%20dokumenter/Forms/AllItems.aspx?id=' + encodeURIComponent(SP_SITE() + '/Delte dokumenter/Vendingslister/' + dd) },
      { t: 'FIDO', s: 'Bane NOR', u: 'https://fido.banenor.no/Rolle/Foerer' },
      { t: 'GTPS', s: 'Lokposisjoner', u: 'https://gtps2.cargonet.no/login.page' },
      { t: 'Lokparkering', s: 'Alnabru', u: 'https://alnabru.cnlok.org' },
      { t: 'SharePoint', s: 'Operativ driftsinformasjon CN', u: sp },
    ];
    return `<div class="hdr"><div class="grow"><h1>Lenker</h1></div></div><ol class="list">` + links.map((l) => `<li><a class="task drive" href="${esc(l.u)}" target="_blank" rel="noopener" style="text-decoration:none;color:inherit">
      <div class="t-main"><b>${esc(l.t)}</b><span>${esc(l.s)}</span></div><span style="font-size:20px;opacity:.5">›</span></a></li>`).join('')
      + `<li style="margin-top:12px"><button class="task" data-act="orig"><div class="t-main"><b class="light">Vanlig TOPAS</b><span>Åpne den originale siden</span></div></button></li></ol>`;
  }

  const ICON_BACK = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 18l-6-6 6-6"/></svg>';
  const ICON_REFRESH = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5"/></svg>';

  let lastView = '';
  let pendingScroll = true;
  function render() {
    if (!root) return;
    if (S.dayAuto && S.plan) S.day = autoDay();
    const scroll = mainEl.scrollTop;
    let html = S.view === 'tog' ? renderTog() : S.view === 'sirk' ? renderSirk() : S.view === 'lenker' ? renderLenker() : renderDag();
    if (S.view === 'dag') { lokBannerShown = false; const lb = lokBanner(); html = skjemaBanner() + lb + skiftRef() + html + skiftParts().park; }
    if (S.view === 'dag' || S.view === 'tog') html = circBanner() + html;
    // behold fokus i søkefeltet
    const active = root.activeElement && root.activeElement.dataset && root.activeElement.dataset.inp;
    const caret = active ? root.activeElement.selectionStart : 0;
    const telEl = root.querySelector('[data-telinp]');
    const telVal = telEl ? telEl.value : null;
    if (S.meny) {
      const m = S.meny, url = SP_URL() + '#fd-tog=' + m.id + '&dato=' + m.date;
      html += `<div class="lpmeny-bg" data-act="lpclose"></div><div class="lpmeny" role="menu" aria-label="Tog ${esc(m.id)}">
        <div class="lp-tit">Tog ${esc(m.id)}</div>
        <button role="menuitem" data-act="train" data-id="${esc(m.id)}" data-date="${esc(m.date)}">Vis toget</button>
        <a role="menuitem" href="${esc(url)}" target="_blank" rel="noopener">Vognopptak</a>
        <button role="menuitem" data-act="lokrefresh" data-id="${esc(m.id)}" data-date="${esc(m.date)}">Hent lokparkering på nytt</button>
        <button class="lp-av" data-act="lpclose">Avbryt</button></div>`;
    }
    mainEl.innerHTML = html;
    if (telVal != null) { const n = root.querySelector('[data-telinp]'); if (n) { n.value = telVal; n.focus(); } }
    root.querySelectorAll('.tabs button[data-v]').forEach((b) => b.classList.toggle('on', b.dataset.v === S.view));
    if (active) { const el = root.querySelector(`[data-inp="${active}"]`); if (el) { el.focus(); el.setSelectionRange(caret, caret); } }
    const key = S.view + (S.train ? S.train.id : '') + S.day + S.togFane;
    if (key !== lastView) { lastView = key; pendingScroll = true; mainEl.scrollTop = 0; }
    else mainEl.scrollTop = scroll;
    // Som vanlig TOPAS: hopp til der du er (pågående oppgave / togets posisjon) så snart det finnes
    if (pendingScroll) {
      const cur = mainEl.querySelector('[data-cur]');
      if (cur) { cur.scrollIntoView({ block: 'center' }); pendingScroll = false; }
    }
  }

  // ---------- oppdatering ----------
  async function refresh(force) {
    S.err = '';
    S.loading = true;
    try {
      loadCircs().then(() => render()).catch(() => null); // for banneret om ukvitterte sirkulærer
      if (S.view === 'dag') {
        await loadPlan(force);
        render();
        const p = curPlan();
        const drives = tasksOf(p).filter((t) => t.type === 'DRIVING.TRAIN');
        await Promise.all(drives.map((t) => loadTrain(trainNo(t.display), isoDate(p.date), force).catch(() => null)));
      } else if (S.view === 'tog') {
        if (!S.plan) await loadPlan(false).catch(() => null);
        if (!S.train) S.train = pickTrain();
        if (S.train) { await Promise.all([loadTrain(S.train.id, S.train.date, force), loadEvents(), S.togFane === 'trafikk' ? loadTraffic(S.train.id, S.train.date, force) : null]); }
      } else if (S.view === 'sirk') {
        if (force) S.circs = null;
        await loadCircs();
      }
    } catch (e) {
      S.err = 'Klarte ikke hente data (' + e.message + '). Er du fortsatt innlogget?';
    }
    S.loading = false;
    render();
  }

  // velg toget som pågår eller er neste i dagens dagsverk
  function allDrives() {
    const out = [];
    for (const k of ['prev', 'curr', 'next']) {
      const p = S.plan && S.plan[k];
      if (!p) continue;
      for (const t of tasksOf(p)) if (t.type === 'DRIVING.TRAIN') out.push({ t, p });
    }
    const seen = new Set();
    return out.filter((x) => { const key = x.t.display + x.t.startTime; if (seen.has(key)) return false; seen.add(key); return true; })
      .sort((a, b) => new Date(a.t.startTime) - new Date(b.t.startTime));
  }
  // Når er en kjøreoppgave faktisk ferdig? Med sanntid: faktisk eller beregnet tid der du går av.
  // Er toget forsinket, varer oppgaven (og dagsverket) lenger enn planen – appen skal ikke hoppe
  // videre til neste dagsverk eller tog før du faktisk er framme.
  function effEnd(t, date) {
    const plan = new Date(t.endTime).getTime();
    if (t.type !== 'DRIVING.TRAIN') return plan;
    const c = S.trains[trainNo(t.display) + '|' + date];
    const d = c && c.data;
    if (!d || !d.stops) return plan;
    const st = d.stops.find((x) => x.stopId === t.endStation);
    if (st) {
      const a = actT(st);
      if (a != null) return a;
      const e = st.estimatedArrivalTime || st.estimatedDepartureTime;
      if (e) return Math.max(plan, new Date(e).getTime());
    }
    const ts = trainStatus(d);
    if (ts && !ts.finished && d.delayInMinutes > 0) return plan + d.delayInMinutes * 60e3;
    return plan;
  }
  // Forsinkelsen fra siste kjøreoppgave før `t` i samme økt (for å flytte oppgaver som kommer etter et forsinket tog)
  function shiftFor(t, p) {
    const st = new Date(t.startTime).getTime();
    let best = null;
    for (const x of tasksOf(p)) {
      if (x.type !== 'DRIVING.TRAIN') continue;
      const xe = new Date(x.endTime).getTime();
      if (xe <= st && st - xe < 3 * 3600e3 && (!best || xe > new Date(best.endTime).getTime())) best = x;
    }
    return best ? Math.max(0, effEnd(best, isoDate(p.date)) - new Date(best.endTime).getTime()) : 0;
  }
  function taskOngoing(t, p, t0) {
    const sh = t.type === 'DRIVING.TRAIN' ? 0 : shiftFor(t, p);
    const st = new Date(t.startTime).getTime() + sh;
    const en = t.type === 'DRIVING.TRAIN' ? effEnd(t, isoDate(p.date)) : new Date(t.endTime).getTime() + sh;
    return st <= t0 && en > t0;
  }

  // Toget du kjører nå, ellers det neste. Det forrige bare når det er mer enn 24 t til neste.
  function pickTrain() {
    const all = allDrives(), t0 = now();
    if (!all.length) return null;
    const pick = (x) => ({ id: trainNo(x.t.display), date: isoDate(x.p.date), start: x.t.startTime, end: x.t.endTime });
    const cur = all.find((x) => new Date(x.t.startTime) <= t0 && effEnd(x.t, isoDate(x.p.date)) > t0);
    if (cur) return pick(cur);
    const next = all.find((x) => new Date(x.t.startTime) > t0);
    const prev = [...all].reverse().find((x) => effEnd(x.t, isoDate(x.p.date)) <= t0);
    if (next && (new Date(next.t.startTime) - t0 <= 24 * 3600e3 || !prev)) return pick(next);
    return prev ? pick(prev) : null;
  }
  // Fortell appen hvilket tog som er ditt neste (for FIDO, lok og vognopptak)
  let lastToldNext = '';
  function tellAppNext() {
    if (!APP) return;
    const t0 = now();
    const list = allDrives().filter((x) => effEnd(x.t, isoDate(x.p.date)) > t0).slice(0, 4)
      .map((x) => { const b = blockOf(x.t.startTime); return { id: trainNo(x.t.display), date: isoDate(x.p.date), start: x.t.startTime, end: x.t.endTime, oppmote: b ? b.st.toISOString() : '', park: isParkTrain(trainNo(x.t.display), x.t.startTime), fra: shortName(x.t.startStationName || x.t.startStation), til: shortName(x.t.endStationName || x.t.endStation), dv: ((x.p && x.p.dutyAggregates) || []).map((d) => d.dutyId).filter(Boolean).join(', ') }; });
    const key = JSON.stringify(list);
    if (key !== lastToldNext && list.length) { lastToldNext = key; toApp({ next: list }); }
  }

  function onClick(e) {
    const b = e.target.closest('[data-act]');
    if (!b) return;
    const a = b.dataset.act, v = b.dataset.v;
    if (S.meny) { S.meny = null; if (a === 'lpclose') { render(); return; } }
    if (a === 'tab') { if (APP && v !== APP && toApp({ go: v })) return; S.view = v; render(); refresh(false); }
    else if (a === 'day') { S.day = v; S.dayAuto = false; render(); refresh(false); }
    else if (a === 'refresh') refresh(true);
    else if (a === 'train' && APP && APP !== 'tog' && toApp({ train: { id: b.dataset.id, date: b.dataset.date } })) return;
    else if (a === 'train') { S.train = { id: b.dataset.id, date: b.dataset.date }; S.view = 'tog'; S.togFane = 'sanntid'; render(); refresh(false); }
    else if (a === 'cf') { S.circFilter = v; render(); }
    else if (a === 'togmeny') { S.togMeny = !S.togMeny; render(); }
    else if (a === 'atc') { S.showAtc = !S.showAtc; render(); }
    else if (a === 'kart') { toApp({ kart: v }); }
    else if (a === 'lokrefresh') { toApp({ lokRefresh: b.dataset.id ? { id: b.dataset.id, date: b.dataset.date } : true }); }
    else if (a === 'steder') { toApp({ steder: v || '' }); }
    else if (a === 'togdata') { skift[b.dataset.key] = { lagt: Date.now() }; saveSkift(); render(); }
    else if (a === 'prognose') { S.prognose = v; try { localStorage.setItem('jobb-prognose', v); } catch (e) { /* privat */ } render(); }
    else if (a === 'sporvalg') {
      const opts = b.dataset.opts.split(',');
      toApp({ sporvalg: { key: b.dataset.key, felt: b.dataset.felt, valg: opts[0] === 'totrinn' ? [] : opts, totrinn: opts[0] === 'totrinn', valgt: b.dataset.val, tittel: b.dataset.title } });
    }
    else if (a === 'skjema') {
      const key = b.dataset.tog + '|' + b.dataset.dato;
      const aapne = b.dataset.aapne === '1';
      if (!aapne) { skjemaDone[key] = { svar: v, status: 'sender', at: Date.now() }; saveSkjema(); }
      toApp({ skjema: { svar: v, tog: b.dataset.tog, dato: b.dataset.dato, aapne } });
      render();
    }
    else if (a === 'skiftmin') { const k = b.dataset.key; skift[k] = { ...(skift[k] || {}), min: v === '1' }; saveSkift(); render(); }
    else if (a === 'tlsave') { const i = root.querySelector('[data-tlinp]'); const n = i && i.value.trim(); if (n) { try { localStorage.setItem(TL_KEY, n); } catch (e) { /* privat modus */ } } render(); }
    else if (a === 'togfane') { S.togFane = v; render(); refresh(false); }
    else if (a === 'addtel') { S.editTel = b.dataset.emp; render(); const i = root.querySelector('[data-telinp]'); if (i) i.focus(); }
    else if (a === 'savetel') {
      const i = root.querySelector('[data-telinp]');
      const val = i ? i.value.trim() : '';
      if (val) tels[b.dataset.emp] = val; else delete tels[b.dataset.emp];
      saveTels(); S.editTel = null; render();
    }
    else if (a === 'circ') { const id = b.dataset.id; openOriginal(`/resources/circulars#pdfId=${encodeURIComponent(id)}&pdfOrigin=documentdistribution-circulars&pdfName=${encodeURIComponent(id)}`); }
    else if (a === 'orig') openOriginal(b.dataset.path || '');
  }
  let qTimer;
  function onInput(e) {
    const k = e.target.dataset && e.target.dataset.inp;
    if (!k) return;
    S[k] = e.target.value;
    clearTimeout(qTimer);
    qTimer = setTimeout(render, 150);
  }

  let timer, starting = false, lastTry = 0;
  async function start() {
    if (host || starting) return;
    if (/^\/login/.test(location.pathname)) { unhide(); return; } // la innloggingen være i fred
    starting = true; lastTry = now();
    try { await loadPlan(true); } catch (e) {
      starting = false;
      showReturnPill('Skall: ' + (/40[13]/.test(e.message) ? 'logg inn' : 'feil – trykk'));
      return;
    }
    starting = false;
    const pill = document.getElementById('topas-skall-pill');
    if (pill) pill.remove();
    mount();
    render();
    refresh(false);
    clearInterval(timer);
    timer = setInterval(() => { if (host && document.visibilityState === 'visible') refresh(S.view !== 'sirk'); }, 30000);
  }

  // Appen: oppdater skallet i stedet for å laste hele siden (da glimter vanlig TOPAS)
  window.__jobbRefresh = () => {
    if (host) { pendingScroll = true; refresh(true); return true; }
    return false;
  };

  // Svar fra arket med sporknapper
  window.__jobbSetSpor = (key, felt, val) => {
    skift[key] = { ...(skift[key] || {}), [felt]: val };
    saveSkift();
    if (host) render();
  };
  window.__jobbSetInfo = (all) => { S.info = all || {}; if (host) render(); };
  // Etter en stund borte: vis toget du kjører nå / skal kjøre (som ved første åpning)
  window.__jobbResetTrain = () => { S.train = null; S.togFane = 'sanntid'; if (host) { pendingScroll = true; refresh(true); } };

  window.__jobbShowTrain = (id, date) => {
    S.train = { id: String(id), date: String(date) }; S.togFane = 'sanntid';
    if (host) { render(); refresh(false); }
  };
  // Ny dag (appen har stått åpen over natta): velg dagens dagsverk igjen
  let lastDay = osloToday();
  setInterval(() => { if (osloToday() !== lastDay) { lastDay = osloToday(); S.dayAuto = true; S.planAt = 0; if (host) refresh(true); } }, 60000);

  document.addEventListener('visibilitychange', () => { if (host && document.visibilityState === 'visible') refresh(true); });

  if (sessionStorage.getItem(OFF_KEY)) showReturnPill();
  else start();
})();
