// Budsjett – API for Tors YNAB-inspirerte budsjettapp.
// Alle data ligger i det private skjemaet «budsjett» og nås bare herfra (aldri via anon-nøkkelen).
// Bankdata hentes via Enable Banking (PSD2, kun lesing).
import postgres from "npm:postgres@3.4.5";
import { createSign, createHash, randomUUID } from "node:crypto";
import { Buffer } from "node:buffer";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 3 });
const EB = "https://api.enablebanking.com";
const SUPA = Deno.env.get("SUPABASE_URL")!;
const CALLBACK = `${SUPA}/functions/v1/budsjett/callback`;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-budsjett-token, authorization, apikey",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (d: unknown, status = 200) =>
  new Response(JSON.stringify(d), { status, headers: { ...cors, "content-type": "application/json; charset=utf-8" } });

class Feil extends Error { constructor(m: string, public status = 400) { super(m); } }

// ---------- tilgang ----------
// Appen sender Tors vanlige Supabase-innlogging (samme som Gjøreliste). Synk-jobben bruker en nøkkel fra Vault.
// Hvem som er eier, står i budsjett.innstillinger («eiere»), så ingen adresser ligger i koden.
let eiere: string[] | null = null;
let tokenHash: string | null = null;
const godkjenteJwt = new Map<string, number>();
async function sjekkTilgang(req: Request) {
  const t = req.headers.get("x-budsjett-token");
  if (t) {
    if (!tokenHash) {
      const [r] = await sql`select verdi #>> '{}' as h from budsjett.innstillinger where id = 'app_token_sha256'`;
      tokenHash = r?.h ?? null;
    }
    if (tokenHash && createHash("sha256").update(t).digest("hex") === tokenHash) return;
    throw new Feil("Ikke tilgang", 401);
  }
  const auth = req.headers.get("authorization") ?? "";
  const jwt = auth.replace(/^Bearer\s+/i, "");
  if (!jwt) throw new Feil("Ikke logget inn", 401);
  const cache = godkjenteJwt.get(jwt);
  if (cache && cache > Date.now()) return;
  const r = await fetch(`${SUPA}/auth/v1/user`, {
    headers: { Authorization: `Bearer ${jwt}`, apikey: req.headers.get("apikey") ?? Deno.env.get("SUPABASE_ANON_KEY") ?? "" },
  });
  if (!r.ok) throw new Feil("Ikke logget inn", 401);
  const u = await r.json();
  if (!eiere) {
    const [e] = await sql`select verdi from budsjett.innstillinger where id = 'eiere'`;
    eiere = ((e?.verdi ?? []) as string[]).map((x) => x.toLowerCase());
  }
  if (!eiere.includes(String(u?.email ?? "").toLowerCase())) throw new Feil("Ikke tilgang", 403);
  godkjenteJwt.set(jwt, Date.now() + 5 * 60 * 1000);
}

// ---------- Enable Banking ----------
function ebJwt() {
  const appId = Deno.env.get("EB_APP_ID");
  const key = Deno.env.get("EB_PRIVATE_KEY");
  if (!appId || !key) throw new Feil("Enable Banking er ikke satt opp ennå (mangler EB_APP_ID / EB_PRIVATE_KEY).", 503);
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const iat = Math.floor(Date.now() / 1000);
  const data = `${b64({ typ: "JWT", alg: "RS256", kid: appId })}.${b64({ iss: "enablebanking.com", aud: "api.enablebanking.com", iat, exp: iat + 3600 })}`;
  const pem = key.includes("\\n") ? key.replaceAll("\\n", "\n") : key;
  const sig = createSign("RSA-SHA256").update(data).sign(pem).toString("base64url");
  return `${data}.${sig}`;
}

async function eb(path: string, init: RequestInit = {}, psu?: Record<string, string>) {
  const r = await fetch(EB + path, {
    ...init,
    headers: { Authorization: `Bearer ${ebJwt()}`, "Content-Type": "application/json", ...(psu ?? {}), ...(init.headers ?? {}) },
  });
  const txt = await r.text();
  let body: any = null;
  try { body = txt ? JSON.parse(txt) : null; } catch { body = txt; }
  if (!r.ok) {
    const e = new Feil(`Enable Banking ${r.status}: ${typeof body === "string" ? body : JSON.stringify(body)}`, r.status >= 500 ? 502 : 400);
    (e as any).ebStatus = r.status;
    (e as any).ebBody = body;
    throw e;
  }
  return body;
}

// Lager et forståelig kontonavn: produktnavn + fire siste sifre (kontoinnehaverens navn er ikke nyttig).
function kontonavn(a: any, bank: string): string {
  const holder = String(a.name ?? "").trim().toUpperCase();
  const kandidater = [a.product, a.details, a.name].map((x) => String(x ?? "").trim()).filter((x) => x && x.toUpperCase() !== holder);
  const nr = String(a.account_id?.iban ?? a.account_id?.other?.identification ?? a.identification_hash ?? "").replace(/\s/g, "");
  const siste = nr.length >= 4 ? ` ·${nr.slice(-4)}` : "";
  return `${kandidater[0] ?? (kontotype(a) === "kredittkort" ? `${bank} kort` : bank)}${siste}`;
}

function kontotype(a: any): string {
  const t = `${a.cash_account_type ?? ""} ${a.product ?? ""} ${a.name ?? ""}`.toLowerCase();
  if ((a.cash_account_type ?? "") === "CARD" || /kort|card|kreditt|credit|mastercard|visa/.test(t)) return "kredittkort";
  if ((a.cash_account_type ?? "") === "SVGS" || /spare|saving|høyrente|hoyrente/.test(t)) return "sparekonto";
  if (/lån|lan |loan/.test(t)) return "lan";
  return "brukskonto";
}

async function sikreKortkategori(kontoId: string, navn: string) {
  await sql`
    insert into budsjett.kategorier (gruppe_id, navn, spesial, kort_konto_id)
    select g.id, ${navn}, 'kortbetaling', ${kontoId}::uuid from budsjett.kategorigrupper g
    where g.navn = 'Kredittkortbetalinger'
    on conflict (kort_konto_id) do nothing`;
}

function velgSaldo(balances: any[], type: string): number | null {
  if (!balances?.length) return null;
  const pref = type === "kredittkort"
    ? ["CLBD", "ITBD", "XPCD", "ITAV", "CLAV", "OTHR"]
    : ["CLBD", "ITBD", "XPCD", "ITAV", "CLAV", "OTHR"];
  for (const p of pref) {
    const b = balances.find((x) => x.balance_type === p);
    if (b) return Number(b.balance_amount?.amount);
  }
  return Number(balances[0].balance_amount?.amount);
}

// Kategorisering, rensing av motpartnavn og paring av overføringer skjer i databasen
// (budsjett.autokategoriser), så de kan justeres uten ny utrulling av funksjonen.
async function autoKategoriser() {
  await sql`select budsjett.autokategoriser()`;
}

async function synkKobling(k: any, psu?: Record<string, string>) {
  const kontoer = await sql`select * from budsjett.kontoer where kobling_id = ${k.id} and eb_konto_uid is not null and not lukket and not manuell`;
  let nyeTotalt = 0;
  for (const konto of kontoer) {
    try {
      let saldo: number | null = null;
      try {
        const bal = await eb(`/accounts/${konto.eb_konto_uid}/balances`, {}, psu);
        saldo = velgSaldo(bal?.balances ?? [], konto.type);
      } catch (e) { if ((e as any).ebStatus === 401 || (e as any).ebStatus === 403) throw e; }

      const [sist] = await sql`select max(dato) d, count(*) n from budsjett.transaksjoner where konto_id = ${konto.id} and kilde = 'bank'`;
      const forste = Number(sist.n) === 0;
      const fra = forste
        ? new Date(Date.now() - 530 * 864e5)
        : new Date(new Date(sist.d).getTime() - 10 * 864e5);
      const rader: any[] = [];
      let cont: string | undefined;
      let sider = 0;
      do {
        const q = new URLSearchParams({ date_from: fra.toISOString().slice(0, 10), transaction_status: "BOOK" });
        if (cont) q.set("continuation_key", cont);
        let r: any;
        try {
          r = await eb(`/accounts/${konto.eb_konto_uid}/transactions?${q}`, {}, psu);
        } catch (e) {
          // Banken tillater kortere historikk enn vi ba om: prøv igjen fra datoen banken oppgir.
          const tidligst = (e as any).ebBody?.detail?.date_from;
          if ((e as any).ebStatus !== 422 || !tidligst || cont) throw e;
          q.set("date_from", String(tidligst).slice(0, 10));
          r = await eb(`/accounts/${konto.eb_konto_uid}/transactions?${q}`, {}, psu);
        }
        for (const t of r?.transactions ?? []) {
          if (t.status && t.status !== "BOOK") continue;
          const belopAbs = Number(t.transaction_amount?.amount ?? 0);
          const belop = t.credit_debit_indicator === "DBIT" ? -Math.abs(belopAbs) : Math.abs(belopAbs);
          const dato = t.booking_date ?? t.value_date ?? t.transaction_date;
          const motpart = (t.credit_debit_indicator === "DBIT" ? t.creditor?.name : t.debtor?.name) ?? null;
          const tekst = [...(t.remittance_information ?? []), t.note].filter(Boolean).join(" ").trim() || null;
          const ref = t.entry_reference ?? t.transaction_id ??
            createHash("sha1").update(`${dato}|${belop}|${motpart}|${tekst}|${t.balance_after_transaction?.balance_amount?.amount ?? ""}`).digest("hex");
          if (!dato) continue;
          rader.push({ konto_id: konto.id, dato, belop, motpart: motpart ?? (tekst ? tekst.slice(0, 60) : null), tekst, kilde: "bank", eb_ref: ref, ra: JSON.stringify(t) });
        }
        cont = r?.continuation_key || undefined;
        sider++;
      } while (cont && sider < 50);

      let nye = 0;
      if (rader.length) {
        const res = await sql`insert into budsjett.transaksjoner ${(sql as any)(rader, "konto_id", "dato", "belop", "motpart", "tekst", "kilde", "eb_ref", "ra")}
          on conflict (konto_id, eb_ref) do nothing returning id`;
        nye = res.length;
      }
      nyeTotalt += nye;

      if (saldo !== null) {
        await sql`update budsjett.kontoer set saldo_bank = ${saldo}, saldo_tid = now() where id = ${konto.id}`;
        if (forste) {
          // Startsaldo slik at saldoen i appen stemmer med banken.
          const [s] = await sql`select coalesce(sum(belop),0)::float8 s, min(dato) d from budsjett.transaksjoner where konto_id = ${konto.id}`;
          const start = Math.round((saldo - s.s) * 100) / 100;
          if (start !== 0) {
            const d = s.d ? new Date(new Date(s.d).getTime() - 864e5).toISOString().slice(0, 10) : new Date().toISOString().slice(0, 10);
            await sql`insert into budsjett.transaksjoner (konto_id, dato, belop, motpart, kilde, godkjent, kategori_id)
              values (${konto.id}, ${d}, ${start}, 'Startsaldo', 'startsaldo', true,
                ${konto.type === "kredittkort" ? null : sql`(select id from budsjett.kategorier where spesial = 'inntekt' limit 1)`})`;
          }
        }
      }
      await sql`insert into budsjett.synklogg (kobling_id, konto_id, nye) values (${k.id}, ${konto.id}, ${nye})`;
    } catch (e) {
      const st = (e as any).ebStatus;
      await sql`insert into budsjett.synklogg (kobling_id, konto_id, feil) values (${k.id}, ${konto.id}, ${String((e as Error).message).slice(0, 500)})`;
      if (st === 401 || st === 403) {
        await sql`update budsjett.bankkoblinger set status = 'utlopt', feil = ${String((e as Error).message).slice(0, 300)} where id = ${k.id}`;
        break;
      }
    }
  }
  await sql`update budsjett.bankkoblinger set sist_synk = now() where id = ${k.id}`;
  await autoKategoriser();
  return nyeTotalt;
}

async function synkAlle(psu?: Record<string, string>) {
  const koblinger = await sql`select * from budsjett.bankkoblinger where status = 'aktiv'`;
  let nye = 0;
  for (const k of koblinger) nye += await synkKobling(k, psu);
  await sql`update budsjett.bankkoblinger set status = 'utlopt' where status = 'aktiv' and gyldig_til < now()`;
  return { nye, koblinger: koblinger.length };
}

// Legger kontoene fra en sesjon inn i budsjett.kontoer. Noen kortutstedere sender tom kontoliste
// i svaret på /sessions – da hentes sesjonen og kontodetaljene på nytt.
async function registrerKontoer(k: any, kontoer: any[], sessionId: string) {
  let liste: any[] = kontoer;
  if (!liste.length && sessionId) {
    const s = await eb(`/sessions/${sessionId}`);
    const uids: string[] = (s.accounts ?? []).map((x: any) => typeof x === "string" ? x : x.uid).filter(Boolean);
    liste = [];
    for (const uid of uids) {
      try { liste.push({ ...(await eb(`/accounts/${uid}/details`)), uid }); }
      catch (_) { liste.push({ uid }); }
    }
  }
  for (const a of liste) {
    const uid = a.uid;
    if (!uid) continue;
    const iban = a.account_id?.iban ?? a.account_id?.other?.identification ?? null;
    const navn = kontonavn(a, k.aspsp);
    const type = /mastercard|kort|card|visa|norwegian|eurobonus/i.test(k.aspsp) && kontotype(a) === "brukskonto" ? "kredittkort" : kontotype(a);
    const [fra] = iban
      ? await sql`select id from budsjett.kontoer where iban = ${iban} limit 1`
      : await sql`select id from budsjett.kontoer where eb_konto_uid = ${uid} or (bank = ${k.aspsp} and navn = ${navn}) limit 1`;
    let id: string;
    if (fra) {
      id = fra.id;
      await sql`update budsjett.kontoer set eb_konto_uid = ${uid}, kobling_id = ${k.id}, lukket = false, ra = ${JSON.stringify(a)} where id = ${id}`;
    } else {
      const [ny] = await sql`insert into budsjett.kontoer (navn, type, bank, kobling_id, eb_konto_uid, iban, pa_budsjett, ra)
        values (${navn}, ${type}, ${k.aspsp}, ${k.id}, ${uid}, ${iban}, ${type !== "lan"}, ${JSON.stringify(a)}) returning id`;
      id = ny.id;
    }
    if (type === "kredittkort") await sikreKortkategori(id, navn);
  }
  return liste.length;
}

// ---------- callback etter BankID ----------
async function callback(url: URL) {
  const state = url.searchParams.get("state");
  const code = url.searchParams.get("code");
  const feil = url.searchParams.get("error");
  const side = (tittel: string, tekst: string) =>
    new Response(`<!doctype html><html lang="no"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${tittel}</title><body style="font:17px -apple-system,system-ui;padding:40px 24px;text-align:center;color:#111">
<h2>${tittel}</h2><p>${tekst}</p><p><a href="budsjett://koblet" style="display:inline-block;margin-top:16px;padding:12px 22px;border-radius:12px;background:#0a7f5a;color:#fff;text-decoration:none">Tilbake til Budsjett</a></p>
<script>setTimeout(function(){location.href='budsjett://koblet'},1200)</script></body></html>`,
      { headers: { "content-type": "text/html; charset=utf-8" } });
  if (!state) return side("Noe gikk galt", "Mangler state.");
  const [k] = await sql`select * from budsjett.bankkoblinger where state = ${state}`;
  if (!k) return side("Noe gikk galt", "Fant ikke koblingen.");
  // Siden kan bli åpnet to ganger (koden kan bare brukes én gang) – er koblingen allerede aktiv, er alt i orden.
  if (k.status === "aktiv" && k.eb_session_id) return side("Banken er koblet til ✓", `${k.aspsp} er koblet.`);
  if (feil || !code) {
    await sql`update budsjett.bankkoblinger set status = 'feil', feil = ${feil ?? "ingen kode"} where id = ${k.id}`;
    return side("Koblingen ble avbrutt", "Du kan prøve igjen fra appen.");
  }
  const s = await eb(`/sessions`, { method: "POST", body: JSON.stringify({ code }) });
  await sql`update budsjett.bankkoblinger set eb_session_id = ${s.session_id}, status = 'aktiv',
    gyldig_til = ${s.access?.valid_until ?? null}, feil = null where id = ${k.id}`;
  await registrerKontoer(k, s.accounts ?? [], s.session_id);
  try { await synkKobling({ ...k, status: "aktiv" }); } catch (_) { /* synk prøves igjen senere */ }
  return side("Banken er koblet til ✓", `${k.aspsp} er koblet. Transaksjonene hentes nå.`);
}

// ---------- handlinger fra appen ----------
const forsteIMnd = (d?: string) => {
  const x = d ? new Date(d) : new Date();
  return `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, "0")}-01`;
};

async function handling(navn: string, b: any, req: Request) {
  const psu = {
    "Psu-Ip-Address": (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim() || "127.0.0.1",
    "Psu-User-Agent": req.headers.get("user-agent") ?? "Budsjett",
  };
  switch (navn) {
    case "oversikt": {
      const m = forsteIMnd(b.maned);
      const [r] = await sql`select budsjett.oversikt(${m}::date) o, budsjett.pengealder() a`;
      const koblinger = await sql`select id, aspsp, status, gyldig_til, sist_synk, feil from budsjett.bankkoblinger where status <> 'slettet' order by opprettet`;
      return { ...r.o, pengealder: r.a, koblinger };
    }
    case "transaksjoner": {
      const lim = Math.min(Number(b.limit ?? 200), 1000);
      const rows = await sql`
        select t.id, t.konto_id, k.navn konto, t.dato::text dato, t.belop::float8 belop, t.motpart, t.tekst, t.notat,
               t.kategori_id, c.navn kategori, t.overforing_konto_id, ok.navn overforing_konto,
               t.godkjent, t.avstemt, t.flagg, t.kilde, t.forslag, t.detalj,
               (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'kategori_id', d.kategori_id, 'belop', d.belop::float8, 'notat', d.notat)), '[]') from budsjett.transaksjon_deler d where d.transaksjon_id = t.id) deler
        from budsjett.transaksjoner t
        join budsjett.kontoer k on k.id = t.konto_id
        left join budsjett.kategorier c on c.id = t.kategori_id
        left join budsjett.kontoer ok on ok.id = t.overforing_konto_id
        where (${b.konto_id ?? null}::uuid is null or t.konto_id = ${b.konto_id ?? null}::uuid)
          and (${b.kategori_id ?? null}::uuid is null or t.kategori_id = ${b.kategori_id ?? null}::uuid
               or exists (select 1 from budsjett.transaksjon_deler d where d.transaksjon_id = t.id and d.kategori_id = ${b.kategori_id ?? null}::uuid))
          and (${b.maned ?? null}::date is null or date_trunc('month', t.dato) = ${b.maned ?? null}::date)
          and (not ${!!b.ukategorisert} or (t.kategori_id is null and t.overforing_konto_id is null and t.kilde <> 'startsaldo'
               and not exists (select 1 from budsjett.transaksjon_deler d where d.transaksjon_id = t.id) and k.pa_budsjett))
          and (not ${!!b.ikke_godkjent} or not t.godkjent)
          and (${b.sok ?? null}::text is null or t.motpart ilike '%' || ${b.sok ?? null} || '%' or t.tekst ilike '%' || ${b.sok ?? null} || '%' or t.notat ilike '%' || ${b.sok ?? null} || '%')
        order by t.dato desc, t.opprettet desc limit ${lim} offset ${Number(b.offset ?? 0)}`;
      return { transaksjoner: rows };
    }
    case "sett_kategori": {
      const ids: string[] = b.ids ?? [b.id];
      await sql`update budsjett.transaksjoner set kategori_id = ${b.kategori_id ?? null}, overforing_konto_id = null,
        overforing_par_id = null, godkjent = true, endret = now() where id = any(${ids}::uuid[])`;
      if (b.husk && b.motpart) {
        await sql`delete from budsjett.regler where monster = ${b.motpart}`;
        await sql`insert into budsjett.regler (monster, kategori_id) values (${b.motpart}, ${b.kategori_id})`;
        await sql`update budsjett.transaksjoner set kategori_id = ${b.kategori_id}, endret = now()
          where motpart = ${b.motpart} and kategori_id is null and overforing_konto_id is null and not godkjent`;
      }
      return { ok: true };
    }
    case "godkjenn": {
      await sql`update budsjett.transaksjoner set godkjent = true, endret = now() where id = any(${b.ids}::uuid[])`;
      return { ok: true };
    }
    case "fordel": {
      const m = forsteIMnd(b.maned);
      await sql`insert into budsjett.fordeling (kategori_id, maned, belop) values (${b.kategori_id}, ${m}, ${b.belop})
        on conflict (kategori_id, maned) do update set belop = excluded.belop`;
      return { ok: true };
    }
    case "flytt": {
      const m = forsteIMnd(b.maned);
      await sql.begin(async (tx) => {
        if (b.fra_kategori_id) await tx`insert into budsjett.fordeling (kategori_id, maned, belop) values (${b.fra_kategori_id}, ${m}, ${-b.belop})
          on conflict (kategori_id, maned) do update set belop = budsjett.fordeling.belop + excluded.belop`;
        if (b.til_kategori_id) await tx`insert into budsjett.fordeling (kategori_id, maned, belop) values (${b.til_kategori_id}, ${m}, ${b.belop})
          on conflict (kategori_id, maned) do update set belop = budsjett.fordeling.belop + excluded.belop`;
      });
      return { ok: true };
    }
    case "auto_fordel": {
      // modus: 'mal' (fyll opp mål), 'forrige' (samme som forrige måned), 'brukt_forrige' (det som ble brukt forrige måned), 'null' (nullstill)
      const m = forsteIMnd(b.maned);
      const [o] = await sql`select budsjett.oversikt(${m}::date) o`;
      const kat = (o.o.grupper ?? []).flatMap((g: any) => g.kategorier ?? []);
      const forrige = new Date(m); forrige.setMonth(forrige.getMonth() - 1);
      const fm = forsteIMnd(forrige.toISOString());
      const [fo] = b.modus === "mal" || b.modus === "null" ? [null] : await sql`select budsjett.oversikt(${fm}::date) o`;
      const fkat = fo ? Object.fromEntries((fo.o.grupper ?? []).flatMap((g: any) => g.kategorier ?? []).map((k: any) => [k.id, k])) : {};
      const valgt: string[] | null = b.kategori_ids ?? null;
      let sum = 0;
      for (const k of kat) {
        if (valgt && !valgt.includes(k.id)) continue;
        let ny: number | null = null;
        if (b.modus === "mal" && k.mal_behov) ny = Number(k.fordelt) + Number(k.mal_behov);
        if (b.modus === "forrige" && fkat[k.id]) ny = Number(fkat[k.id].fordelt);
        if (b.modus === "brukt_forrige" && fkat[k.id]) ny = Math.max(0, -Number(fkat[k.id].aktivitet));
        if (b.modus === "null") ny = 0;
        if (ny === null || ny === Number(k.fordelt)) continue;
        sum += ny - Number(k.fordelt);
        await sql`insert into budsjett.fordeling (kategori_id, maned, belop) values (${k.id}, ${m}, ${ny})
          on conflict (kategori_id, maned) do update set belop = excluded.belop`;
      }
      return { ok: true, fordelt: sum };
    }
    case "transaksjon_lagre": {
      const t = b;
      return await sql.begin(async (tx) => {
        let id = t.id;
        const felt = {
          konto_id: t.konto_id, dato: t.dato, belop: t.belop, motpart: t.motpart ?? null, tekst: t.tekst ?? null,
          notat: t.notat ?? null, kategori_id: t.overforing_konto_id ? null : (t.kategori_id ?? null),
          overforing_konto_id: t.overforing_konto_id ?? null, flagg: t.flagg ?? null, godkjent: true,
        };
        if (id) {
          const [gammel] = await tx`select * from budsjett.transaksjoner where id = ${id}`;
          await tx`update budsjett.transaksjoner set ${tx(felt)}, endret = now() where id = ${id}`;
          // fjern gammelt overføringspar hvis det ikke lenger er overføring
          if (gammel?.overforing_par_id && !t.overforing_konto_id) {
            await tx`update budsjett.transaksjoner set overforing_konto_id = null, overforing_par_id = null where id = ${gammel.overforing_par_id}`;
            await tx`update budsjett.transaksjoner set overforing_par_id = null where id = ${id}`;
          }
        } else {
          const [ny] = await tx`insert into budsjett.transaksjoner ${tx({ ...felt, kilde: "manuell" })} returning id`;
          id = ny.id;
        }
        if (t.overforing_konto_id) {
          const [cur] = await tx`select * from budsjett.transaksjoner where id = ${id}`;
          let par = cur.overforing_par_id;
          if (!par) {
            // finn motposten fra banken, ellers lag den
            const [funnet] = await tx`select id from budsjett.transaksjoner where konto_id = ${t.overforing_konto_id}
              and belop = ${-cur.belop} and abs(dato - ${cur.dato}::date) <= 5 and overforing_par_id is null and id <> ${id}
              order by abs(dato - ${cur.dato}::date) limit 1`;
            if (funnet) par = funnet.id;
            else {
              const [motkonto] = await tx`select navn from budsjett.kontoer where id = ${cur.konto_id}`;
              const [ny] = await tx`insert into budsjett.transaksjoner (konto_id, dato, belop, motpart, overforing_konto_id, kilde, godkjent)
                values (${t.overforing_konto_id}, ${cur.dato}, ${-cur.belop}, ${"Overføring: " + motkonto.navn}, ${cur.konto_id}, 'manuell', true) returning id`;
              par = ny.id;
            }
          }
          await tx`update budsjett.transaksjoner set overforing_par_id = ${par}, overforing_konto_id = ${t.overforing_konto_id} where id = ${id}`;
          await tx`update budsjett.transaksjoner set overforing_par_id = ${id}, overforing_konto_id = ${cur.konto_id},
            kategori_id = null, godkjent = true where id = ${par}`;
        }
        if (Array.isArray(t.deler)) {
          await tx`delete from budsjett.transaksjon_deler where transaksjon_id = ${id}`;
          if (t.deler.length > 1) {
            for (const d of t.deler) await tx`insert into budsjett.transaksjon_deler (transaksjon_id, kategori_id, belop, notat)
              values (${id}, ${d.kategori_id ?? null}, ${d.belop}, ${d.notat ?? null})`;
            await tx`update budsjett.transaksjoner set kategori_id = null where id = ${id}`;
          }
        }
        return { ok: true, id };
      });
    }
    case "transaksjon_slett": {
      const [t] = await sql`select * from budsjett.transaksjoner where id = ${b.id}`;
      if (t?.kilde === "bank") throw new Feil("Transaksjoner fra banken kan ikke slettes. Gi dem en kategori eller marker dem som overføring.");
      if (t?.overforing_par_id) await sql`delete from budsjett.transaksjoner where id = ${t.overforing_par_id} and kilde <> 'bank'`;
      await sql`delete from budsjett.transaksjoner where id = ${b.id}`;
      return { ok: true };
    }
    case "kategorier": {
      const rows = await sql`select k.id, k.navn, k.gruppe_id, g.navn gruppe, k.spesial, k.skjult, k.mal_type, k.mal_belop::float8 mal_belop,
          k.mal_dato::text mal_dato, k.notat, k.sortering from budsjett.kategorier k left join budsjett.kategorigrupper g on g.id = k.gruppe_id
          order by g.sortering, k.sortering, k.navn`;
      const grupper = await sql`select * from budsjett.kategorigrupper order by sortering`;
      return { kategorier: rows, grupper };
    }
    case "kategori_lagre": {
      const f = {
        gruppe_id: b.gruppe_id, navn: b.navn, skjult: !!b.skjult, mal_type: b.mal_type ?? null,
        mal_belop: b.mal_belop ?? null, mal_dato: b.mal_dato ?? null, notat: b.notat ?? null, sortering: b.sortering ?? 0,
      };
      if (b.id) { await sql`update budsjett.kategorier set ${sql(f)} where id = ${b.id}`; return { ok: true, id: b.id }; }
      const [n] = await sql`insert into budsjett.kategorier ${sql(f)} returning id`;
      return { ok: true, id: n.id };
    }
    case "gruppe_lagre": {
      const f = { navn: b.navn, sortering: b.sortering ?? 0, skjult: !!b.skjult };
      if (b.id) { await sql`update budsjett.kategorigrupper set ${sql(f)} where id = ${b.id}`; return { ok: true, id: b.id }; }
      const [n] = await sql`insert into budsjett.kategorigrupper ${sql(f)} returning id`;
      return { ok: true, id: n.id };
    }
    case "konto_lagre": {
      const f = { navn: b.navn, type: b.type ?? "brukskonto", pa_budsjett: b.pa_budsjett ?? (b.type !== "lan"), rente: b.rente ?? null, lukket: !!b.lukket, sortering: b.sortering ?? 0 };
      let id = b.id;
      // Ved endring beholdes rente og sortering hvis appen ikke sender dem.
      if (id) await sql`update budsjett.kontoer set navn = ${f.navn}, type = ${f.type}, pa_budsjett = ${f.pa_budsjett}, lukket = ${f.lukket},
        rente = coalesce(${b.rente ?? null}::numeric, rente), sortering = coalesce(${b.sortering ?? null}::int, sortering) where id = ${id}`;
      else {
        const [n] = await sql`insert into budsjett.kontoer ${sql(f)} returning id`;
        id = n.id;
        if (b.startsaldo) await sql`insert into budsjett.transaksjoner (konto_id, dato, belop, motpart, kilde, godkjent, kategori_id)
          values (${id}, ${b.dato ?? new Date().toISOString().slice(0, 10)}, ${b.startsaldo}, 'Startsaldo', 'startsaldo', true,
          ${f.pa_budsjett && f.type !== "kredittkort" ? sql`(select id from budsjett.kategorier where spesial = 'inntekt' limit 1)` : null})`;
      }
      if (f.type === "kredittkort" && f.pa_budsjett) await sikreKortkategori(id, f.navn);
      return { ok: true, id };
    }
    case "avstem": {
      const [s] = await sql`select coalesce(sum(belop),0)::float8 s from budsjett.transaksjoner where konto_id = ${b.konto_id}`;
      const diff = Math.round((Number(b.saldo) - s.s) * 100) / 100;
      const [k] = await sql`select type, pa_budsjett from budsjett.kontoer where id = ${b.konto_id}`;
      if (diff !== 0) await sql`insert into budsjett.transaksjoner (konto_id, dato, belop, motpart, kilde, godkjent, avstemt, kategori_id)
        values (${b.konto_id}, current_date, ${diff}, 'Avstemming', 'manuell', true, true,
        ${k.pa_budsjett ? sql`(select id from budsjett.kategorier where spesial = 'inntekt' limit 1)` : null})`;
      await sql`update budsjett.transaksjoner set avstemt = true where konto_id = ${b.konto_id}`;
      return { ok: true, justering: diff };
    }
    case "banker": {
      const r = await eb(`/aspsps?country=${b.land ?? "NO"}&psu_type=personal`);
      return { banker: (r?.aspsps ?? []).map((a: any) => ({ navn: a.name, land: a.country, logo: a.logo, beta: a.beta, maks_dager: a.maximum_consent_validity ? Math.floor(a.maximum_consent_validity / 86400) : null })) };
    }
    case "koble": {
      const state = randomUUID();
      let maksSek = 180 * 86400;
      try {
        const r = await eb(`/aspsps?country=${b.land ?? "NO"}`);
        const a = (r?.aspsps ?? []).find((x: any) => x.name === b.aspsp);
        if (a?.maximum_consent_validity) maksSek = a.maximum_consent_validity;
      } catch (_) { /* bruk standard */ }
      const gyldig = new Date(Date.now() + (maksSek - 3600) * 1000).toISOString();
      await sql`insert into budsjett.bankkoblinger (aspsp, land, state) values (${b.aspsp}, ${b.land ?? "NO"}, ${state})`;
      const r = await eb(`/auth`, {
        method: "POST",
        body: JSON.stringify({ access: { valid_until: gyldig }, aspsp: { name: b.aspsp, country: b.land ?? "NO" }, state, redirect_url: CALLBACK, psu_type: "personal" }),
      }, psu);
      return { url: r.url };
    }
    case "synk": return await synkAlle(navn === "synk" && b.fra_app ? psu : undefined);
    case "oppdater_kontoer": {
      // Henter kontodetaljer på nytt og retter navn/type for kontoer som fortsatt heter som innehaveren.
      const kontoer = await sql`select k.*, b.aspsp from budsjett.kontoer k join budsjett.bankkoblinger b on b.id = k.kobling_id where k.eb_konto_uid is not null`;
      const ut: any[] = [];
      for (const k of kontoer) {
        try {
          const d = await eb(`/accounts/${k.eb_konto_uid}/details`, {}, psu);
          const navn = kontonavn(d, k.aspsp);
          const type = kontotype(d);
          await sql`update budsjett.kontoer set ra = ${JSON.stringify(d)},
            navn = case when ${!!b.tving} or navn = ${String(d.name ?? "")} or navn ilike '%sparhell%' then ${navn} else navn end,
            type = case when ${!!b.tving} or navn ilike '%sparhell%' then ${type} else type end,
            iban = coalesce(iban, ${d.account_id?.iban ?? null}) where id = ${k.id}`;
          ut.push({ id: k.id, navn, type });
        } catch (e) { ut.push({ id: k.id, feil: (e as Error).message }); }
      }
      return { kontoer: ut };
    }
    case "registrer_kontoer": {
      // Henter kontoene for aktive koblinger som ikke har fått noen kontoer, og synker dem.
      const koblinger = await sql`select b.* from budsjett.bankkoblinger b where b.status = 'aktiv' and b.eb_session_id is not null
        and not exists (select 1 from budsjett.kontoer k where k.kobling_id = b.id)`;
      const ut: any[] = [];
      for (const k of koblinger) {
        try {
          const n = await registrerKontoer(k, [], k.eb_session_id);
          const nye = n ? await synkKobling(k) : 0;
          ut.push({ bank: k.aspsp, kontoer: n, nye });
        } catch (e) { ut.push({ bank: k.aspsp, feil: (e as Error).message }); }
      }
      return { koblinger: ut };
    }
    case "skill_ut": {
      // Gjør en undergruppe i Diverse om til en egen kategori og flytter transaksjonene dit.
      const [r] = await sql`select budsjett.skill_ut(${b.detalj}, ${b.navn ?? b.detalj}, ${b.gruppe_id ?? null}) r`;
      return r.r;
    }
    case "undergrupper": {
      // Undergruppene i Diverse (fra forslagene), med antall og sum – grunnlag for å skille ut nye kategorier.
      const rader = await sql`
        select coalesce(t.detalj, 'Annet') detalj, count(*)::int antall, round(-sum(t.belop))::float8 sum,
               round(-sum(t.belop) filter (where t.dato >= (date_trunc('month', current_date) - interval '3 months')) / 3)::float8 snitt_mnd
        from budsjett.transaksjoner t join budsjett.kategorier k on k.id = t.kategori_id
        where k.navn = 'Diverse' and not k.skjult group by 1 order by 3 desc`;
      return { undergrupper: rader };
    }
    case "historikk": {
      const [r] = await sql`select budsjett.historikk(${Number(b.maneder ?? 18)}::int) h`;
      return r.h;
    }
    case "koblinger": return { koblinger: await sql`select id, aspsp, status, gyldig_til, sist_synk, feil, opprettet from budsjett.bankkoblinger order by opprettet` };
    case "kobling_slett": {
      const [k] = await sql`select * from budsjett.bankkoblinger where id = ${b.id}`;
      if (k?.eb_session_id) { try { await eb(`/sessions/${k.eb_session_id}`, { method: "DELETE" }); } catch (_) { /* ok */ } }
      await sql`update budsjett.bankkoblinger set status = 'slettet' where id = ${b.id}`;
      await sql`update budsjett.kontoer set eb_konto_uid = null where kobling_id = ${b.id}`;
      return { ok: true };
    }
    case "regler": return { regler: await sql`select r.*, k.navn kategori from budsjett.regler r left join budsjett.kategorier k on k.id = r.kategori_id order by r.monster` };
    case "regel_slett": { await sql`delete from budsjett.regler where id = ${b.id}`; return { ok: true }; }
    case "motparter": return { motparter: (await sql`select motpart, count(*) n from budsjett.transaksjoner where motpart is not null group by 1 order by 2 desc limit 300`).map((r) => r.motpart) };
    case "plan": {
      // Grunnlag for langtidsplanen: snitt siste 3 hele måneder, gjeld og mål.
      const snitt = await sql`
        select k.id, k.navn, g.navn gruppe, k.spesial, round(-sum(p.belop) / 3, 0)::float8 snitt_mnd
        from budsjett.posteringer p join budsjett.kategorier k on k.id = p.kategori_id
        left join budsjett.kategorigrupper g on g.id = k.gruppe_id
        where not p.intern_overforing and p.maned >= (date_trunc('month', current_date) - interval '3 months')::date
          and p.maned < date_trunc('month', current_date)::date and p.kilde <> 'startsaldo'
        group by 1, 2, 3, 4 order by 5 desc`;
      const gjeld = await sql`
        select k.id, k.navn, k.type, k.rente::float8 rente, coalesce(sum(t.belop),0)::float8 saldo
        from budsjett.kontoer k left join budsjett.transaksjoner t on t.konto_id = k.id
        where k.type in ('kredittkort','lan') and not k.lukket group by 1 having coalesce(sum(t.belop),0) < 0`;
      const mal = await sql`select id, navn, type, malbelop::float8 malbelop, dato::text dato, konto_id, kategori_id, manedlig::float8 manedlig, notat, ferdig from budsjett.langtidsmal order by ferdig, dato nulls last`;
      return { snitt, gjeld, mal };
    }
    case "langtidsmal_lagre": {
      const f = { navn: b.navn, type: b.type ?? "sparing", malbelop: b.malbelop ?? null, dato: b.dato ?? null, konto_id: b.konto_id ?? null, kategori_id: b.kategori_id ?? null, manedlig: b.manedlig ?? null, notat: b.notat ?? null, ferdig: !!b.ferdig };
      if (b.id) { await sql`update budsjett.langtidsmal set ${sql(f)} where id = ${b.id}`; return { ok: true, id: b.id }; }
      const [n] = await sql`insert into budsjett.langtidsmal ${sql(f)} returning id`;
      return { ok: true, id: n.id };
    }
    case "langtidsmal_slett": { await sql`delete from budsjett.langtidsmal where id = ${b.id}`; return { ok: true }; }
    default: throw new Feil(`Ukjent handling: ${navn}`, 404);
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  const url = new URL(req.url);
  const sti = url.pathname.split("/").filter(Boolean).pop() ?? "";
  try {
    if (sti === "callback") return await callback(url);
    await sjekkTilgang(req);
    const body = req.method === "POST" ? await req.json().catch(() => ({})) : Object.fromEntries(url.searchParams);
    const navn = sti === "budsjett" ? (body.handling ?? "oversikt") : sti;
    return json(await handling(navn, body, req));
  } catch (e) {
    const st = e instanceof Feil ? e.status : 500;
    console.error(e);
    return json({ feil: (e as Error).message }, st);
  }
});
