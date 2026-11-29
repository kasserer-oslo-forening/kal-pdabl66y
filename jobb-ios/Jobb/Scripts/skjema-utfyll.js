// Fyller ut «I rute til stammen»-skjemaet (Microsoft Forms) i Jobb-appen.
// Krysser av svaret du valgte (Ja/Nei) og fyller inn tog og dato der feltene finnes.
// Trykker ALDRI på Send – det gjør du selv etter å ha sett over.
(function () {
  'use strict';
  if (!/forms\.(cloud\.microsoft|office\.com)$/.test(location.hostname)) return;
  const want = window.__jobbSkjema || {};
  if (!want.svar) return;
  const done = new WeakSet();

  function setValue(el, val) {
    const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, val);
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }
  const norDate = (iso) => { const [y, m, d] = String(iso).split('-'); return d && m && y ? `${d}.${m}.${y}` : iso; };

  function fill() {
    const qs = document.querySelectorAll('[data-automation-id="questionItem"], [role="group"], .office-form-question');
    let any = false;
    qs.forEach((q) => {
      if (done.has(q)) return;
      const title = (q.querySelector('[data-automation-id="questionTitle"], .question-title-box, [role="heading"]') || q).textContent || '';
      // Ja/Nei-spørsmål
      const radios = [...q.querySelectorAll('input[type=radio]')];
      if (radios.length) {
        const re = want.svar === 'ja' ? /^\s*ja\b/i : /^\s*nei\b/i;
        const pick = radios.find((r) => {
          const lab = r.closest('label') || q.querySelector(`label[for="${r.id}"]`) || r.parentElement;
          return re.test((r.value || '') + ' ') || re.test(lab ? lab.textContent : '');
        });
        if (pick) { if (!pick.checked) pick.click(); done.add(q); any = true; }
        return;
      }
      // Tekst- og datofelt
      const inp = q.querySelector('input[type=text], input:not([type]), input[type=number], input[type=date], textarea');
      if (!inp || inp.value) return;
      if (/tog(nr|nummer)?\b|tognummer|tog\s*nr/i.test(title) && want.tog) { setValue(inp, want.tog); done.add(q); any = true; }
      else if (/dato/i.test(title) && want.dato) { setValue(inp, inp.type === 'date' ? want.dato : norDate(want.dato)); done.add(q); any = true; }
    });
    if (any) {
      const send = document.querySelector('[data-automation-id="submitButton"], button[type=submit]');
      if (send) { send.style.outline = '3px solid #34c759'; send.style.outlineOffset = '3px'; send.scrollIntoView({ block: 'center', behavior: 'smooth' }); }
    }
  }
  let n = 0;
  const t = setInterval(() => { fill(); if (++n > 40) clearInterval(t); }, 500);
})();
