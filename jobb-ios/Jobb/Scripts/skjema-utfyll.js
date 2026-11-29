// «Forsinkelser tog / Lok til stamme» (Microsoft Forms) i Jobb-appen.
// Spørsmålene: 1 Dato fra utgangsstasjon (dd.MM.yyyy), 2 Tognummer, 3 Type rapportering
// («Lok til stamme (kun Alnabru)»), 4 Var loket på stammen minst 40 min før avgangstiden? (Ja/Nei).
// Fyller ut alt og kontrollerer feltene. Med auto: true (du trykket Ja/Nei i Dagsverk) trykker
// skriptet også Send og melder tilbake til appen om skjemaet ble sendt. Ellers trykker du Send selv.
(function () {
  'use strict';
  if (!/forms\.(cloud\.microsoft|office\.com)$/.test(location.hostname)) return;
  const want = window.__jobbSkjema || {};
  if (!want.svar || window.__jobbSkjemaKjort) return;
  window.__jobbSkjemaKjort = true;

  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const report = (ok, msg, extra) => {
    try { window.webkit.messageHandlers.jobbSkjema.postMessage({ ok, msg, ...(extra || {}) }); } catch (e) { /* ark uten melding */ }
  };
  async function waitFor(fn, ms) {
    const end = Date.now() + ms;
    while (Date.now() < end) { const v = fn(); if (v) return v; await sleep(250); }
    return null;
  }
  const questions = () => [...document.querySelectorAll('[data-automation-id="questionItem"]')];
  const titleOf = (q) => ((q.querySelector('[data-automation-id="questionTitle"]') || q).textContent || '').replace(/\s+/g, ' ');
  const findQ = (re) => questions().find((q) => re.test(titleOf(q)));
  const norDate = (iso) => { const [y, m, d] = String(iso).split('-'); return `${d}.${m}.${y}`; };
  function press(el) {
    const o = { bubbles: true, cancelable: true, view: window };
    for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) el.dispatchEvent(new (t.startsWith('pointer') ? PointerEvent : MouseEvent)(t, o));
    el.click();
  }
  function setValue(el, val) {
    el.focus();
    const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, val);
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }
  const blur = (el) => { el.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); el.blur(); el.dispatchEvent(new FocusEvent('focusout', { bubbles: true })); };

  async function run() {
    if (!await waitFor(() => questions().length >= 3, 20000)) {
      return report(false, /login|signin|logg inn|pålogging/i.test(location.href + document.title) ? 'Ikke innlogget i Microsoft – åpne skjemaet og logg inn' : 'Fant ikke spørsmålene i skjemaet');
    }
    const dato = norDate(want.dato);
    // 1 Dato
    const qd = findQ(/dato/i);
    const di = qd && qd.querySelector('input');
    if (!di) return report(false, 'Fant ikke datofeltet');
    if (di.value !== dato) { setValue(di, dato); blur(di); await sleep(400); }
    // 2 Tognummer
    const qt = findQ(/tognummer|tog\s*nr/i);
    const ti = qt && qt.querySelector('input, textarea');
    if (!ti) return report(false, 'Fant ikke feltet for tognummer');
    if (ti.value !== want.tog) { setValue(ti, want.tog); blur(ti); await sleep(200); }
    // 3 Type rapportering: Lok til stamme
    const qr = findQ(/type rapportering/i);
    if (!qr) return report(false, 'Fant ikke «Type rapportering»');
    if (!/lok til stamme/i.test(qr.textContent)) {
      const trig = qr.querySelector('[aria-haspopup="listbox"], [role="combobox"], [role="button"], button');
      if (!trig) return report(false, 'Fant ikke nedtrekkslisten for type rapportering');
      press(trig);
      const opt = await waitFor(() => [...document.querySelectorAll('[role="option"]')].find((o) => /lok til stamme/i.test(o.textContent)), 5000);
      if (!opt) return report(false, 'Fant ikke valget «Lok til stamme»');
      press(opt);
      await sleep(500);
    }
    // 4 Var loket på stammen minst 40 min før? (vises først etter at typen er valgt)
    const q4 = await waitFor(() => findQ(/40\s*min|på stammen/i), 6000);
    if (!q4) return report(false, 'Spørsmålet om 40 min dukket ikke opp');
    const re = want.svar === 'ja' ? /^\s*ja\s*$/i : /^\s*nei\s*$/i;
    const labelText = (el) => (el.getAttribute('aria-label') || (el.closest('label') || el.parentElement || el).textContent || '').trim();
    const choice = [...q4.querySelectorAll('input[type=radio], [role="radio"]')].find((el) => re.test(labelText(el)) || re.test(el.value || ''));
    if (!choice) return report(false, 'Fant ikke Ja/Nei');
    const isOn = () => choice.checked === true || choice.getAttribute('aria-checked') === 'true';
    if (!isOn()) { press(choice.closest('label') || choice); await sleep(300); }
    if (!isOn()) { press(choice); await sleep(300); }

    // Kontroller før sending
    const feil = [];
    if (di.value !== dato) feil.push(`dato er «${di.value}»`);
    if (ti.value !== want.tog) feil.push(`tognummer er «${ti.value}»`);
    if (!/lok til stamme/i.test(qr.textContent)) feil.push('type er ikke Lok til stamme');
    if (!isOn()) feil.push(`${want.svar === 'ja' ? 'Ja' : 'Nei'} er ikke krysset av`);
    const oppsummering = `${dato} · ${want.tog} · Lok til stamme · ${want.svar === 'ja' ? 'Ja' : 'Nei'}`;
    const send = document.querySelector('[data-automation-id="submitButton"]') || [...document.querySelectorAll('button')].find((b) => /^\s*send\s*$/i.test(b.textContent));
    if (feil.length) return report(false, 'Ikke sendt: ' + feil.join(', '));
    if (!want.auto) {
      if (send) { send.style.outline = '3px solid #34c759'; send.style.outlineOffset = '3px'; send.scrollIntoView({ block: 'center', behavior: 'smooth' }); }
      return report(true, 'Utfylt – trykk Send', { utfylt: true, oppsummering });
    }
    if (!send) return report(false, 'Fant ikke Send-knappen');
    press(send);
    const ok = await waitFor(() => {
      const t = document.body.innerText || '';
      if (/obligatorisk|required|ugyldig|invalid/i.test(t) && document.querySelector('[data-automation-id="submitButton"]')) return 'feil';
      return !document.querySelector('[data-automation-id="submitButton"]') && /svaret ditt|ble sendt|er sendt|takk|thank|submitted|registrert/i.test(t) ? 'ok' : null;
    }, 20000);
    if (ok === 'ok') report(true, 'Sendt', { sendt: true, oppsummering });
    else if (ok === 'feil') report(false, 'Skjemaet svarte at noe mangler – åpne det og se');
    else report(false, 'Fikk ikke bekreftelse på at skjemaet ble sendt – åpne og sjekk');
  }
  run().catch((e) => report(false, 'Feil i utfyllingen: ' + (e && e.message)));
})();
