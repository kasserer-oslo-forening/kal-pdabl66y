// Henter et øyeblikksbilde fra TPO (SISCOG) mens du er innlogget, så appen kan vise det
// senere uten ny innlogging. Kjøres av appen i TPO-fanen med callAsyncJavaScript.
// Leser bare (GET) – sender aldri inn noe.
// Returnerer JSON-tekst: { hentet, bruker, base, mine[], dagsliste{dato: []}, ledige[], varsler }
return (async () => {
  const user = localStorage.getItem('username');
  if (!user) throw new Error('Ikke innlogget i TPO');
  const pad = (n) => String(n).padStart(2, '0');
  const ymd = (d) => d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
  const addDays = (d, n) => { const x = new Date(d); x.setDate(x.getDate() + n); return x; };
  const today = new Date();

  const svc = async (name, params) => {
    const r = await fetch('/crews/services?name=' + name + '&parameters=' + encodeURIComponent(JSON.stringify({ ...params, user_name: user })));
    if (r.status === 401 || r.status === 403) throw new Error('Ikke innlogget i TPO');
    if (!r.ok) throw new Error(name + ': ' + r.status);
    return new DOMParser().parseFromString(await r.text(), 'text/xml');
  };
  const txt = (el, tag) => { const n = el.getElementsByTagName(tag)[0]; return n ? n.textContent.trim() : ''; };
  const duty = (d) => ({
    id: txt(d, 'duty_display_1') || txt(d, 'duty_company_id'),
    start: txt(d, 'duty_start_date_time'), slutt: txt(d, 'duty_end_date_time'),
    fra: txt(d, 'duty_start_station_id'), til: txt(d, 'duty_end_station_id'),
    varighet: txt(d, 'duty_duration'),
    oppgaver: [...d.getElementsByTagName('task')].map((t) => txt(t, 'task_display')).filter(Boolean),
  });

  // Mine dagsverk: i går og 60 dager fram
  const mineDoc = await svc('get-worker-operational-duties-for-date', {
    start_date: ymd(addDays(today, -1)), end_date: ymd(addDays(today, 60)),
    worker_id: user, include_tasks_p: 'true',
  });
  const mine = [...mineDoc.getElementsByTagName('day')].map((day) => ({
    dato: txt(day, 'date'), type: txt(day, 'day_type_description'), kode: txt(day, 'day_abbreviation'),
    fri: txt(day, 'day_off_p') === 'true',
    dagsverk: [...day.getElementsByTagName('duty')].map(duty),
  }));

  // Stasjoneringssted: der dagsverkene dine starter oftest (ALB som standard)
  const cnt = {};
  for (const d of mine) for (const v of d.dagsverk) if (v.fra) cnt[v.fra] = (cnt[v.fra] || 0) + 1;
  const base = Object.keys(cnt).sort((a, b) => cnt[b] - cnt[a])[0] || 'ALB';

  // Dagsliste (alle på jobb) for i dag og i morgen
  const dagsliste = {};
  for (const off of [0, 1]) {
    const dato = ymd(addDays(today, off));
    const p = new URLSearchParams({
      user_name: user, worker_id: user, language: 'nb-NO',
      'variables[0][id]': 'reality', 'variables[0][value]': 'D',
      'variables[1][id]': 'date', 'variables[1][value]': dato,
      'variables[2][id]': 'bases', 'variables[2][value][0]': base,
    });
    try {
      const r = await fetch('/scsx/daily_duty_list.json?' + p);
      if (!r.ok) continue;
      const j = await r.json();
      const rows = [];
      for (const pb of (j.daily_duty_list_report && j.daily_duty_list_report.personnel_bases) || []) {
        for (const d of (pb.personnel_base && pb.personnel_base.duties) || []) {
          const x = d.duty || {};
          rows.push({ dv: x.company_id || '', navn: x.employee_name || '', start: x.start_time || '', slutt: x.end_time || '', oppgaver: x.tasks || '', materiell: x.materials || '' });
        }
      }
      dagsliste[dato] = rows;
    } catch (e) { /* datoen er ikke tilgjengelig */ }
  }

  // Ledige tjenester på stasjoneringsstedet neste 31 dager (samme periode som kalenderen)
  let ledige = [];
  try {
    const pubDoc = await svc('get-duty-publications-data-for-period', {
      worker_id: user, include_tasks_p: 'true',
      predicates: [{ predicate: { type: 'filter', groups: [{ group: { values: [
        { value: { operator: 'between', internal_name: 'duty_date', options: [{ option: ymd(today) }, { option: ymd(addDays(today, 31)) }] } },
        { value: { operator: '=', internal_name: 'personnel_type', options: [{ option: 'Drivers' }] } },
        { value: { operator: 'in', internal_name: 'personnel_base_id', options: [{ option: base }] } },
      ] } }] } }],
    });
    ledige = [...pubDoc.getElementsByTagName('duty')].map(duty);
  } catch (e) { /* ikke kritisk */ }

  // Varsler (bl.a. svar på henvendelser: innvilget/avslått). Leser alle feltene i hvert varsel.
  let varsler = 0, varselListe = [];
  try {
    const nd = await svc('get-user-web-notifications', { start_idx: '1', end_idx: '50' });
    const ns = [...nd.getElementsByTagName('notification')];
    varsler = ns.length;
    varselListe = ns.map((n) => {
      const o = {};
      for (const c of n.getElementsByTagName('*')) if (!c.children.length && c.textContent.trim()) o[c.tagName] = c.textContent.trim();
      return o;
    });
  } catch (e) { }

  return JSON.stringify({ hentet: new Date().toISOString(), bruker: user, base, mine, dagsliste, ledige, varsler, varselListe });
})();
