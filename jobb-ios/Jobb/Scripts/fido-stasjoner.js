// Kjøres av appen i FIDO-fanen når ruta for toget ditt er åpen (bare lesing).
// Leser per stasjon i rutetabellen: K+, ubetjent (trekant) og antall kunngjøringer for stasjonen.
const tekst = (el) => (el ? el.textContent : '').replace(/\s+/g, ' ').trim();
const norm = (x) => String(x || '').toLowerCase().replace(/[^a-zæøå]/g, '');
const kunngj = [...document.querySelectorAll('.bekjentgjoring')].map((k) => {
  const b = [...k.querySelectorAll(':scope > .block')].find((x) => /^(stasjon|strekning)/i.test(tekst(x.querySelector('.label'))));
  return norm(b ? tekst(b).replace(/^(stasjon|strekning)\s*:?/i, '') : '');
});
const out = [];
for (const tr of document.querySelectorAll('.routeTable tbody tr')) {
  const st = tr.querySelector(':scope > td.stasjon');
  if (!st) continue;
  const navn = tekst(st);
  const cells = [...tr.querySelectorAll(':scope > td')];
  const ord = cells.map(tekst).join(' ');
  const bilder = [...tr.querySelectorAll('img, svg, [title], [aria-label]')]
    .map((i) => [i.getAttribute('alt'), i.getAttribute('title'), i.getAttribute('aria-label'), i.getAttribute('src')].filter(Boolean).join(' ')).join(' ');
  const alt = ord + ' ' + bilder;
  const n = norm(navn);
  out.push({
    navn,
    kpluss: /(^|\s|\b)K\+/.test(alt),
    ubetjent: /ubetjent|trekant|triangle|[△▲⚠]/i.test(alt),
    kunngj: n ? kunngj.filter((k) => k && (k.startsWith(n) || n.startsWith(k))).length : 0,
  });
}
return { stasjoner: out, url: location.pathname };
