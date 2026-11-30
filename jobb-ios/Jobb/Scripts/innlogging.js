// Innlogging i Jobb: husker brukernavn og passord du logger inn med (lagres i nøkkelringen på
// telefonen, aldri i koden), og fyller dem inn og logger inn selv neste gang siden vil ha dem –
// for eksempel når TPO har logget deg ut. Gjelder alle sidene i appen, også Microsoft-innloggingen.
(function () {
  if (window.__jobbLogin) return;
  window.__jobbLogin = true;
  const host = location.hostname;
  const post = (o) => { try { window.webkit.messageHandlers.jobb.postMessage({ innlogging: { host, ...o } }); } catch (e) { /* ikke i appen */ } };
  const vis = (el) => el && el.offsetParent !== null && !el.disabled && !el.readOnly;
  const pwField = () => [...document.querySelectorAll('input[type=password]')].find(vis);
  const userField = (root) => [...(root || document).querySelectorAll('input[type=email], input[type=text], input[type=tel], input:not([type])')]
    .find((i) => vis(i) && !/search|søk|sok|filter/i.test((i.name || '') + (i.id || '') + (i.placeholder || '')));

  // Husk det du skriver inn når du logger inn
  let sisteBruker = '';
  const fang = () => {
    const pw = pwField();
    const u = userField(pw ? pw.closest('form') : null);
    if (u && u.value) sisteBruker = u.value;
    if (pw && pw.value) post({ lagre: true, user: (u && u.value) || sisteBruker, pass: pw.value });
    else if (!pw && u && u.value && (u.type === 'email' || /user|bruker|login|email|epost/i.test((u.name || '') + (u.id || '')))) post({ lagre: true, user: u.value, bareBruker: true });
  };
  document.addEventListener('submit', (e) => { if (e.isTrusted) fang(); }, true);
  document.addEventListener('click', (e) => { if (e.isTrusted && e.target.closest && e.target.closest('button, input[type=submit], input[type=button], [role=button]')) fang(); }, true);
  document.addEventListener('keydown', (e) => { if (e.isTrusted && e.key === 'Enter') fang(); }, true);

  // Be appen om innloggingen når siden viser et tomt innloggingsfelt
  let spurt = 0;
  const sjekk = () => {
    const pw = pwField();
    const u = userField(pw ? pw.closest('form') : null);
    const trenger = (pw && !pw.value) || (!pw && u && !u.value && (u.type === 'email' || /loginfmt|username|brukernavn/i.test((u.name || '') + (u.id || ''))));
    if (trenger && Date.now() - spurt > 5000) { spurt = Date.now(); post({ trenger: true, harPassordfelt: !!pw }); }
  };
  let kø = false;
  new MutationObserver(() => { if (kø) return; kø = true; setTimeout(() => { kø = false; sjekk(); }, 400); })
    .observe(document.documentElement, { childList: true, subtree: true });
  setTimeout(sjekk, 600);

  // Appen fyller inn (og logger inn hvis `send`)
  window.__jobbFyllInn = (user, pass, send) => {
    const pw = pwField();
    const u = userField(pw ? pw.closest('form') : null);
    const sett = (el, v) => {
      const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
      el.focus(); set.call(el, v);
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
      el.dispatchEvent(new Event('blur', { bubbles: true }));
    };
    if (u && user && !u.value) sett(u, user);
    if (pw && pass && !pw.value) sett(pw, pass);
    if (!send) return;
    setTimeout(() => {
      const felt = pw || u;
      const form = felt && felt.closest('form');
      const knapp = (form || document).querySelector('button[type=submit], input[type=submit], #idSIButton9')
        || [...document.querySelectorAll('button, [role=button]')].find((b) => /logg inn|log in|sign in|neste|next|fortsett|continue/i.test(b.textContent || b.value || ''));
      if (knapp) knapp.click();
      else if (form) { if (form.requestSubmit) form.requestSubmit(); else form.submit(); }
    }, 400);
  };

  // Microsoft «Vil du forbli pålogget?» → Ja, så du logges ut sjeldnere
  if (/login\.microsoftonline\.com$/.test(host)) {
    setInterval(() => {
      const ja = document.querySelector('#idSIButton9');
      const kmsi = document.querySelector('#KmsiCheckboxField, input[name=DontShowAgain]');
      if (ja && kmsi && vis(ja)) { kmsi.checked = true; ja.click(); }
    }, 1500);
  }
})();
