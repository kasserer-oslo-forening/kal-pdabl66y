// Henter «Telefonliste lokpersonale» (PDF) fra SharePoint og gjør den om til linjer
// «etternavn;fornavn;telefon;depot». Kjøres av appen i SharePoint-fanen (der du er
// innlogget) med callAsyncJavaScript; returnerer { kilde, endret, linjer }.
// Leser PDF-en selv: pakker ut sidene (deflate), finner tekst og posisjon, og setter
// sammen rader ut fra kolonnene (to tabeller ved siden av hverandre, depot som overskrift).
return (async () => {
  const H = { headers: { Accept: 'application/json;odata=nometadata' } };
  // 1. Finn nyeste telefonliste
  const q = encodeURIComponent("'Telefonliste lokpersonale'");
  const sr = await fetch('/_api/search/query?querytext=' + q + "&rowlimit=20&selectproperties='Title,Path,LastModifiedTime'", H);
  if (!sr.ok) throw new Error('Søk i SharePoint feilet (' + sr.status + ')');
  const rows = ((((await sr.json()).PrimaryQueryResult || {}).RelevantResults || {}).Table || {}).Rows || [];
  const docs = rows.map((r) => Object.fromEntries(r.Cells.map((c) => [c.Key, c.Value])))
    .filter((d) => /telefonliste/i.test(d.Path || '') && /\.pdf$/i.test(d.Path || ''))
    .sort((a, b) => String(b.LastModifiedTime).localeCompare(String(a.LastModifiedTime)));
  if (!docs.length) throw new Error('Fant ingen telefonliste på SharePoint');
  const doc = docs[0];
  const url = new URL(doc.Path);
  const resp = await fetch(url.pathname); // allerede URL-kodet
  if (!resp.ok) throw new Error('Klarte ikke laste ned telefonlisten (' + resp.status + ')');
  const buf = new Uint8Array(await resp.arrayBuffer());
  const s = new TextDecoder('latin1').decode(buf);

  // 2. Objekter og sider
  async function inflate(d) {
    const ds = new DecompressionStream('deflate');
    const w = ds.writable.getWriter(); w.write(d).catch(() => {}); w.close().catch(() => {});
    const r = ds.readable.getReader(); const parts = [];
    try { for (;;) { const { value, done } = await r.read(); if (done) break; parts.push(value); } } catch (e) { /* hale etter data */ }
    let n = 0; for (const p of parts) n += p.length;
    const o = new Uint8Array(n); let k = 0; for (const p of parts) { o.set(p, k); k += p.length; }
    return new TextDecoder('latin1').decode(o);
  }
  const objs = {}; // nr -> { dict, stream }
  const objRe = /(\d+)\s+0\s+obj\b/g; let m;
  const starts = []; while ((m = objRe.exec(s))) starts.push({ nr: +m[1], at: m.index, body: m.index + m[0].length });
  for (let i = 0; i < starts.length; i++) {
    const end = i + 1 < starts.length ? starts[i + 1].at : s.length;
    const body = s.slice(starts[i].body, end);
    const si = body.indexOf('stream');
    const o = { dict: si >= 0 ? body.slice(0, si) : body, stream: null };
    if (si >= 0 && /FlateDecode/.test(o.dict)) {
      let st = starts[i].body + si + 6; if (s[st] === '\r') st++; if (s[st] === '\n') st++;
      const e = s.indexOf('endstream', st);
      o.stream = await inflate(buf.slice(st, e));
    }
    objs[starts[i].nr] = o;
  }
  // Komprimerte objektstrømmer (/ObjStm): sider og sidetre ligger ofte her
  for (const nr of Object.keys(objs)) {
    const o = objs[nr];
    if (!o.stream || !/\/Type\s*\/ObjStm/.test(o.dict)) continue;
    const first = +(/\/First\s+(\d+)/.exec(o.dict) || [])[1];
    const n = +(/\/N\s+(\d+)/.exec(o.dict) || [])[1];
    const head = o.stream.slice(0, first).trim().split(/\s+/).map(Number);
    for (let k = 0; k < n; k++) {
      const onr = head[2 * k], off = head[2 * k + 1];
      const next = k + 1 < n ? head[2 * k + 3] : o.stream.length - first;
      if (!objs[onr]) objs[onr] = { dict: o.stream.slice(first + off, first + next), stream: null };
    }
  }
  // Sider i rekkefølge (via /Kids fra /Pages)
  const pageNrs = [];
  const walk = (nr) => {
    const o = objs[nr]; if (!o) return;
    if (/\/Type\s*\/Pages\b/.test(o.dict)) { const k = /\/Kids\s*\[([^\]]*)\]/.exec(o.dict); if (k) for (const r of k[1].matchAll(/(\d+)\s+0\s+R/g)) walk(+r[1]); }
    else if (/\/Type\s*\/Page\b/.test(o.dict)) pageNrs.push(nr);
  };
  const root = Object.keys(objs).find((n) => /\/Type\s*\/Pages\b/.test(objs[n].dict) && !/\/Parent\b/.test(objs[n].dict));
  if (root) walk(+root);
  const pageText = pageNrs.map((nr) => {
    const c = /\/Contents\s*(\[[^\]]*\]|\d+\s+0\s+R)/.exec(objs[nr].dict);
    if (!c) return '';
    return [...c[1].matchAll(/(\d+)\s+0\s+R/g)].map((r) => (objs[+r[1]] && objs[+r[1]].stream) || '').join('\n');
  });

  // 3. Tekstceller med posisjon
  const str = (z) => z.replace(/\\(\d{3})/g, (a, o) => String.fromCharCode(parseInt(o, 8))).replace(/\\(.)/g, '$1');
  function cells(t) {
    const out = []; let lx = 0, ly = 0;
    const re = /(-?[\d.]+)\s+(-?[\d.]+)\s+(-?[\d.]+)\s+(-?[\d.]+)\s+(-?[\d.]+)\s+(-?[\d.]+)\s+Tm|(-?[\d.]+)\s+(-?[\d.]+)\s+T[dD]|\[((?:\\.|[^\]])*)\]\s*TJ|\(((?:\\.|[^)])*)\)\s*Tj|\bBT\b/g;
    let mm;
    while ((mm = re.exec(t))) {
      if (mm[0] === 'BT') { lx = 0; ly = 0; }
      else if (mm[1] !== undefined) { lx = +mm[5]; ly = +mm[6]; }
      else if (mm[7] !== undefined) { lx += +mm[7]; ly += +mm[8]; }
      else {
        let txt = '';
        if (mm[9] !== undefined) { for (const p of (mm[9].match(/\((?:\\.|[^)])*\)|-?[\d.]+/g) || [])) { if (p[0] === '(') txt += str(p.slice(1, -1)); else if (+p < -200) txt += ' '; } }
        else txt = str(mm[10]);
        out.push({ x: lx, y: ly, t: txt });
      }
    }
    out.sort((a, b) => b.y - a.y || a.x - b.x);
    const merged = [];
    for (const c of out) {
      const p = merged[merged.length - 1];
      if (p && Math.abs(p.y - c.y) < 1 && c.x >= p.x && c.x - p.x2 < 6) { p.t += c.t; p.x2 = c.x + c.t.length * 5; }
      else merged.push({ x: c.x, y: c.y, t: c.t, x2: c.x + c.t.length * 5 });
    }
    return merged.map((c) => ({ x: c.x, y: c.y, t: c.t.replace(/\s+/g, ' ').trim() })).filter((c) => c.t);
  }

  // 4. Rader: hvert telefonnummer er en rad; navnene i samme tabellhalvdel og nærmeste høyde
  const TEL = /^(\+?47 ?)?\d{3} ?\d{2} ?\d{3}$|^\d{8}$/;
  const lines = []; const lastHdr = {};
  for (const t of pageText) {
    const cs = cells(t);
    const tels = cs.filter((c) => TEL.test(c.t));
    if (!tels.length) continue;
    const xs = [...new Set(tels.map((c) => Math.round(c.x / 20) * 20))].sort((a, b) => a - b);
    const colOf = (x) => { for (let i = 0; i < xs.length; i++) if (x < xs[i] + 15) return i; return xs.length - 1; };
    const hdrs = cs.filter((c) => /:$/.test(c.t)).map((c) => ({ ...c, col: colOf(c.x), name: c.t.replace(/:$/, '').trim() }));
    const names = cs.filter((c) => !TEL.test(c.t) && !/:$/.test(c.t));
    const rows = tels.map((c) => ({ tel: c, col: colOf(c.x), parts: [] }));
    for (const n of names) {
      const col = colOf(n.x);
      let best = null, bd = 15;
      for (const r of rows) if (r.col === col && n.x < r.tel.x) { const d = Math.abs(r.tel.y - n.y); if (d < bd) { bd = d; best = r; } }
      if (best) best.parts.push(n);
    }
    for (let col = 0; col < xs.length; col++) {
      for (const r of rows.filter((z) => z.col === col).sort((a, b) => b.tel.y - a.tel.y)) {
        const above = hdrs.filter((h) => h.col === col && h.y > r.tel.y).sort((a, b) => a.y - b.y)[0];
        const depot = above ? above.name : (lastHdr[col] || '');
        if (!r.parts.length) continue;
        const xsN = r.parts.map((p) => p.x); const minX = Math.min(...xsN);
        const ln = r.parts.filter((p) => p.x < minX + 30).sort((a, b) => b.y - a.y).map((p) => p.t).join(' ');
        const fn = r.parts.filter((p) => p.x >= minX + 30).sort((a, b) => b.y - a.y || a.x - b.x).map((p) => p.t).join(' ');
        lines.push([ln, fn, r.tel.t.replace(/\s+/g, ' '), depot].map((v) => v.replace(/;/g, ',')).join(';'));
      }
      const lowest = hdrs.filter((h) => h.col === col).sort((a, b) => a.y - b.y)[0];
      if (lowest) lastHdr[col] = lowest.name;
    }
  }
  return { kilde: decodeURIComponent(url.pathname), endret: doc.LastModifiedTime, linjer: lines };
})();
