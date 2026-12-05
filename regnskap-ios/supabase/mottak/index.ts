// Regnskap-mottak – tar imot bilag som Claude finner i meldinger (Beeper: Messenger, WhatsApp, Signal …)
// eller i kasserer-e-posten under den daglige gjennomgangen, og legger dem klare for Regnskap-appen.
// Ingenting går til Fiken herfra: Tor ser bilaget under banklinja i appen og trykker «Hent» selv.
//
//   POST /regnskap-mottak  (multipart: fil + felt)  header x-regnskap-nokkel = vault «regnskap_mottak»
//     felt: kilde (beeper/epost), chat, chat_id, melding_id, indeks, avsender, dato (ISO), tekst, belop, beskrivelse
// Fila lagres i Storage-bøtta «regnskap» under meldinger/…, raden i public.regnskap_meldingsbilag.
//
// Fra appen (Tors innlogging, samme regel som is_owner()):
//   POST /regnskap-mottak/fil        { id }  – fila (til forhåndsvisning)
//   POST /regnskap-mottak/til-fiken  { id }  – legger fila i Fiken-innboksen (Tor har trykket «Hent»)
//   POST /regnskap-mottak/epost-sok  { belop, dato, navn }  – søker i HELE kasserer-postkassen; beløpet sjekkes selv (analyse.ts) og kontekst legges ved
//   POST /regnskap-mottak/epost-fil  { uid, indeks }        – et vedlegg (forhåndsvisning)
//   POST /regnskap-mottak/epost-til-fiken { uid, indeks }   – vedlegget til Fiken-innboksen
import postgres from "npm:postgres@3.4.5";
import { createClient } from "npm:@supabase/supabase-js@2";
import PostalMime from "npm:postal-mime@2.4.4";
import { extractText, getDocumentProxy } from "npm:unpdf@2.2.3";
import { analyser, type Kjent } from "./analyse.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2 });
const lager = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } })
  .storage.from("regnskap");

const SUPA = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const FIKEN = "https://api.fiken.no/api/v2/companies/lokomotivpersonalets-forening-oslo";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "content-type, authorization, apikey", "Access-Control-Allow-Methods": "POST, OPTIONS" };

async function erTor(req: Request) {
  const jwt = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!jwt) return false;
  const r = await fetch(`${SUPA}/auth/v1/user`, { headers: { Authorization: `Bearer ${jwt}`, apikey: req.headers.get("apikey") ?? SERVICE } });
  if (!r.ok) return false;
  const u = await r.json();
  return await sql.begin(async (t) => {
    await t`select set_config('request.jwt.claims', ${JSON.stringify({ sub: u.id, app_metadata: u.app_metadata ?? {} })}, true)`;
    const [x] = await t`select public.is_owner() as ok`;
    return x?.ok === true;
  });
}

async function hentFil(id: number) {
  const [b] = await sql`select * from public.regnskap_meldingsbilag where id = ${id}`;
  if (!b?.sti) throw new Error("Fant ikke bilaget");
  const { data, error } = await lager.download(b.sti);
  if (error) throw error;
  return { b, bytes: new Uint8Array(await data.arrayBuffer()) };
}


// ---------------- Kasserer-postkassen (Gmail via IMAP, samme innlogging som Brev/innsamleren) ----------------
const GOOGLE_CLIENT_ID = "519873067283-3ncrts506266do5o4nvgafrrvbj5a5ne.apps.googleusercontent.com";
const dec = new TextDecoder("utf-8", { fatal: false });
const enc = new TextEncoder();
type Svar = { tekst: string; lit: Uint8Array[] };
class Imap {
  private conn!: Deno.TlsConn;
  private buf = new Uint8Array(0);
  private tag = 0;
  async koble(host: string, port: number) { this.conn = await Deno.connectTls({ hostname: host, port }); await this.linje(); }
  private async fyll() {
    const c = new Uint8Array(65536);
    const n = await this.conn.read(c);
    if (n === null) return false;
    const ny = new Uint8Array(this.buf.length + n); ny.set(this.buf); ny.set(c.subarray(0, n), this.buf.length); this.buf = ny;
    return true;
  }
  private async linje(): Promise<string> {
    while (true) {
      const i = this.buf.indexOf(10);
      if (i >= 0) { const l = dec.decode(this.buf.subarray(0, i)).replace(/\r$/, ""); this.buf = this.buf.subarray(i + 1); return l; }
      if (!(await this.fyll())) throw new Error("IMAP-forbindelsen ble brutt");
    }
  }
  private async bytes(n: number) {
    const ut = new Uint8Array(n);
    let pos = Math.min(n, this.buf.length);
    ut.set(this.buf.subarray(0, pos)); this.buf = this.buf.subarray(pos);
    while (pos < n) { const r = await this.conn.read(ut.subarray(pos)); if (r === null) throw new Error("IMAP-forbindelsen ble brutt"); pos += r; }
    return ut;
  }
  async cmd(k: string, skjul = false): Promise<Svar[]> {
    const t = "A" + (++this.tag);
    await this.conn.write(enc.encode(`${t} ${k}\r\n`));
    const svar: Svar[] = [];
    while (true) {
      let l = await this.linje();
      if (l.startsWith(t + " ")) { if (!/^\S+ OK/i.test(l)) throw new Error(skjul ? "Innloggingen ble avvist" : l.slice(t.length + 1, 200)); return svar; }
      if (l.startsWith("+")) { await this.conn.write(enc.encode("\r\n")); continue; }
      const s: Svar = { tekst: "", lit: [] };
      while (true) {
        const m = l.match(/\{(\d+)\}$/);
        if (!m) { s.tekst += l; break; }
        s.tekst += l.slice(0, -m[0].length) + `\u0000${s.lit.length}\u0000`;
        s.lit.push(await this.bytes(Number(m[1])));
        l = await this.linje();
      }
      svar.push(s);
    }
  }
  async ut() { try { await this.cmd("LOGOUT"); } catch { /* */ } try { this.conn.close(); } catch { /* */ } }
}

async function kassererPostkasse(): Promise<Imap> {
  const [k] = await sql`select k.brukernavn, k.imap_host, k.imap_port, s.decrypted_secret as hemmelighet
    from public.brev_push_kontoer k left join vault.decrypted_secrets s on s.id = k.hemmelighet_id where k.epost like 'kasserer' || chr(64) || '%' limit 1`;
  if (!k?.hemmelighet) throw new Error("Fant ikke innloggingen til kasserer-e-posten (Ekte push i Brev)");
  const r = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: GOOGLE_CLIENT_ID, refresh_token: k.hemmelighet, grant_type: "refresh_token" }) });
  const j = await r.json();
  if (!j.access_token) throw new Error("Google-innloggingen for kasserer-e-posten må fornyes i Brev");
  const imap = new Imap();
  await imap.koble(k.imap_host, k.imap_port);
  await imap.cmd("AUTHENTICATE XOAUTH2 " + btoa(`user=${k.brukernavn}\x01auth=Bearer ${j.access_token}\x01\x01`), true);
  const liste = await imap.cmd('LIST "" "*"');
  let alle = "[Gmail]/All Mail";
  for (const s of liste) {
    const m = s.tekst.match(/^\* LIST \(([^)]*)\) (?:"[^"]*"|NIL) (.+)$/i);
    if (m && /\\All\b/i.test(m[1])) { alle = m[2].trim().replace(/^"(.*)"$/, "$1"); break; }
  }
  await imap.cmd(`EXAMINE "${alle}"`);
  return imap;
}

function belopTekster(b: number): string[] {
  const v = Math.abs(Math.round(b * 100)) / 100;
  const h = Math.trunc(v), o = String(Math.round((v - h) * 100)).padStart(2, "0");
  const tusen = String(h).replace(/\B(?=(\d{3})+(?!\d))/g, " ");
  const ut = [`${h},${o}`, `${h}.${o}`];
  if (h >= 1000) ut.push(`${tusen},${o}`, `${tusen.replace(/ /g, ".")},${o}`);
  if (o === "00") ut.push(`${h},-`, `kr ${h}`, `${h} kr`);
  return [...new Set(ut)];
}
const gDato = (d: Date) => `${d.getUTCFullYear()}/${d.getUTCMonth() + 1}/${d.getUTCDate()}`;

async function pdfTekst(bytes: ArrayBuffer): Promise<string> {
  try {
    const { text } = await extractText(await getDocumentProxy(new Uint8Array(bytes)), { mergePages: true });
    return String(text ?? "").slice(0, 20000);
  } catch { return ""; }
}

// 0.11: Gmail-søket er bare grovsortering. Hvert treff sjekkes nøyaktig (analyse.ts): hovedbeløpet i e-posten/PDF-en
// må være likt banklinja. E-poster funnet på beløp som ikke stemmer, tas ut. E-poster fra personen vises med «Annet beløp».
async function epostSok(inn: { belop: number; dato: string; navn?: string }) {
  const d = new Date(inn.dato + "T12:00:00Z");
  const etter = gDato(new Date(d.getTime() - 150 * 864e5)), for_ = gDato(new Date(d.getTime() + 60 * 864e5));
  const belop = belopTekster(Number(inn.belop)).map((t) => `"${t}"`).join(" OR ");
  const navn = String(inn.navn ?? "").split(/\s+/)[0]?.replace(/[^\p{L}\-]/gu, "");
  const sok = [`{${belop}} after:${etter} before:${for_}`];
  if (navn && navn.length >= 3 && /^[A-Za-z\-]+$/.test(navn)) sok.push(`from:${navn} (has:attachment OR kvittering OR utlegg OR faktura) after:${gDato(new Date(d.getTime() - 30 * 864e5))} before:${gDato(new Date(d.getTime() + 30 * 864e5))}`);
  const kjente = (await sql`select monster, hvem, gjelder from public.regnskap_kjente_adresser`) as unknown as Kjent[];
  const imap = await kassererPostkasse();
  try {
    const funnet = new Map<number, number>(); // uid -> hvilket søk (0 = beløp, 1 = person)
    for (const [i, q] of sok.entries()) {
      const r = await imap.cmd(`UID SEARCH X-GM-RAW "${q.replace(/"/g, '\\"')}"`);
      const uids = r.flatMap((s) => s.tekst.match(/^\* SEARCH(.*)$/i)?.[1].trim().split(/\s+/).filter(Boolean).map(Number) ?? []);
      for (const u of uids.sort((a, b) => b - a).slice(0, i === 0 ? 14 : 8)) if (!funnet.has(u)) funnet.set(u, i);
    }
    const ut = [];
    let pdfer = 0;
    for (const [uid, fraSok] of funnet.entries()) {
      const meta = await imap.cmd(`UID FETCH ${uid} (RFC822.SIZE)`);
      const str = Number(meta.map((s) => s.tekst).join(" ").match(/RFC822\.SIZE (\d+)/i)?.[1] ?? 0);
      const del = str > 8_000_000 ? "BODY.PEEK[HEADER]" : "BODY.PEEK[]";
      const f = await imap.cmd(`UID FETCH ${uid} (${del})`);
      const raw = f.find((s) => s.lit.length)?.lit[0];
      if (!raw) continue;
      // deno-lint-ignore no-explicit-any
      const e: any = await PostalMime.parse(raw);
      const tekst = String(e.text ?? (e.html ?? "").replace(/<br\s*\/?>|<\/(p|div|tr)>/gi, "\n").replace(/<[^>]+>/g, " "))
        .replace(/[ \t]+/g, " ").replace(/\n\s*\n+/g, "\n").trim();
      type A = { filename?: string; mimeType?: string; content: ArrayBuffer; related?: boolean };
      const alleVedlegg: A[] = e.attachments ?? [];
      const vedlegg = alleVedlegg.map((a, i) =>
        ({ indeks: i, filnavn: a.filename ?? `vedlegg-${i + 1}`, mime: a.mimeType ?? "", storrelse: a.content?.byteLength ?? 0, related: !!a.related }))
        .filter((a) => (/pdf|image\//i.test(a.mime) || /\.(pdf|jpe?g|png|xml)$/i.test(a.filnavn)) && !(a.related && a.storrelse < 60000));
      // Tekst fra PDF-er og EHF-XML (maks 8 PDF-er per søk, under 3 MB, for å holde oss innenfor CPU-grensen)
      const vedleggTekst: string[] = [];
      for (const v of vedlegg) {
        const a = alleVedlegg[v.indeks];
        if (/xml/i.test(v.mime) || /\.xml$/i.test(v.filnavn)) vedleggTekst.push(dec.decode(a.content).replace(/<[^>]+>/g, " ").slice(0, 20000));
        else if ((/pdf/i.test(v.mime) || /\.pdf$/i.test(v.filnavn)) && v.storrelse < 3_000_000 && pdfer < 8) { pdfer++; vedleggTekst.push(await pdfTekst(a.content)); }
      }
      const til = [...(e.to ?? []), ...(e.cc ?? [])].map((t: { name?: string; address?: string }) => ({ navn: t.name ?? "", adresse: t.address ?? "" }));
      const a = analyser({ mal: Number(inn.belop), emne: e.subject ?? "", tekst, vedleggTekst, fra: e.from?.address ?? "", fraNavn: e.from?.name ?? "", til, kjente });
      // Funnet på beløp, men beløpet stemmer ikke: ikke vis den (det var dette som ga «Samme beløp» på en strømregning)
      if (fraSok === 0 && !a.treff) continue;
      ut.push({ uid, dato: e.date ?? null, fra_navn: e.from?.name ?? null, fra: e.from?.address ?? null, emne: e.subject ?? null,
        tekst: tekst.slice(0, 3000), belop_treff: a.treff, sjekket: a.sjekket, annet_belop: a.hoved, kontekst: a.kontekst,
        stor: str > 8_000_000, vedlegg: vedlegg.map(({ indeks, filnavn, mime }) => ({ indeks, filnavn, mime })) });
      if (ut.length >= 8) break;
    }
    ut.sort((x, y) => Number(y.belop_treff) - Number(x.belop_treff));
    return { epost: ut };
  } finally { await imap.ut(); }
}

async function epostVedlegg(uid: number, indeks: number) {
  const imap = await kassererPostkasse();
  try {
    const f = await imap.cmd(`UID FETCH ${Number(uid)} (BODY.PEEK[])`);
    const raw = f.find((s) => s.lit.length)?.lit[0];
    if (!raw) throw new Error("Fant ikke e-posten");
    // deno-lint-ignore no-explicit-any
    const e: any = await PostalMime.parse(raw);
    const a = (e.attachments ?? [])[Number(indeks ?? 0)];
    if (!a) throw new Error("Fant ikke vedlegget");
    return { bytes: new Uint8Array(a.content), mime: a.mimeType || "application/octet-stream", filnavn: a.filename || "vedlegg",
             beskrivelse: [e.from?.name ?? e.from?.address, e.subject].filter(Boolean).join(" – ") };
  } finally { await imap.ut(); }
}

async function tilFikenInnboks(bytes: Uint8Array, mime: string, navn: string, beskrivelse: string) {
  const [t] = await sql`select fiken.token() as t`;
  const fd = new FormData();
  fd.append("name", navn); fd.append("description", beskrivelse.slice(0, 200)); fd.append("filename", navn);
  fd.append("file", new Blob([bytes], { type: mime }), navn);
  const r = await fetch(`${FIKEN}/inbox`, { method: "POST", headers: { Authorization: `Bearer ${t.t}` }, body: fd });
  if (!r.ok) throw new Error(`Fiken svarte ${r.status}: ${(await r.text()).slice(0, 300)}`);
  await sql`select fiken.kjor()`;
}

const trygt = (s: string) => s.replace(/[æÆ]/g, "ae").replace(/[øØ]/g, "o").replace(/[åÅ]/g, "a")
  .normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^A-Za-z0-9._ -]/g, "_").slice(-80) || "fil";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  const handling = new URL(req.url).pathname.split("/").filter(Boolean).pop();
  if (handling === "epost-sok" || handling === "epost-fil" || handling === "epost-til-fiken") {
    try {
      if (!(await erTor(req))) return Response.json({ feil: "Ikke tilgang" }, { status: 403, headers: cors });
      const inn = await req.json().catch(() => ({}));
      if (handling === "epost-sok") return Response.json(await epostSok(inn), { headers: cors });
      const v = await epostVedlegg(Number(inn.uid), Number(inn.indeks ?? 0));
      if (handling === "epost-fil") {
        return new Response(v.bytes, { headers: { ...cors, "content-type": v.mime, "x-filnavn": encodeURIComponent(v.filnavn) } });
      }
      await tilFikenInnboks(v.bytes, v.mime, v.filnavn, v.beskrivelse);
      return Response.json({ ok: true, filnavn: v.filnavn }, { headers: cors });
    } catch (e) {
      return Response.json({ feil: (e as Error).message }, { status: 500, headers: cors });
    }
  }
  if (handling === "fil" || handling === "til-fiken") {
    try {
      if (!(await erTor(req))) return Response.json({ feil: "Ikke tilgang" }, { status: 403, headers: cors });
      const inn = await req.json().catch(() => ({}));
      const { b, bytes } = await hentFil(Number(inn.id));
      if (handling === "fil") {
        return new Response(bytes, { headers: { ...cors, "content-type": b.mime || "application/octet-stream", "x-filnavn": encodeURIComponent(b.filnavn ?? "bilag") } });
      }
      await tilFikenInnboks(bytes, b.mime || "application/octet-stream", b.filnavn || "bilag",
        [b.avsender, b.chat, b.beskrivelse].filter(Boolean).join(" – "));
      await sql`update public.regnskap_meldingsbilag set sendt_fiken = now() where id = ${b.id}`;
      return Response.json({ ok: true }, { headers: cors });
    } catch (e) {
      return Response.json({ feil: (e as Error).message }, { status: 500, headers: cors });
    }
  }
  const [n] = await sql`select decrypted_secret from vault.decrypted_secrets where name = 'regnskap_mottak'`;
  if (!n || (req.headers.get("x-regnskap-nokkel") ?? "") !== n.decrypted_secret) return new Response("nei", { status: 401 });
  try {
    const f = await req.formData();
    const fil = f.get("fil");
    if (!(fil instanceof File)) return Response.json({ feil: "Mangler fil" }, { status: 400 });
    if (fil.size > 15_000_000) return Response.json({ feil: "Fila er for stor" }, { status: 400 });
    const s = (k: string) => { const v = f.get(k); return typeof v === "string" && v.trim() ? v.trim() : null; };
    const chatId = s("chat_id") ?? "ukjent", meldingId = s("melding_id") ?? crypto.randomUUID(), indeks = Number(s("indeks") ?? 0);
    const navn = s("filnavn") ?? fil.name ?? "bilag";
    const sti = `meldinger/${trygt(chatId)}/${trygt(meldingId)}-${indeks}-${trygt(navn)}`;
    const { error } = await lager.upload(sti, new Uint8Array(await fil.arrayBuffer()), { contentType: fil.type || "application/octet-stream", upsert: true });
    if (error) throw error;
    const belop = s("belop") ? Math.abs(Number(String(s("belop")).replace(/\s/g, "").replace(",", "."))) : null;
    const [rad] = await sql`
      insert into public.regnskap_meldingsbilag (kilde, chat, chat_id, melding_id, indeks, avsender, dato, tekst, belop, beskrivelse, filnavn, mime, sti)
      values (${s("kilde") ?? "beeper"}, ${s("chat")}, ${chatId}, ${meldingId}, ${indeks}, ${s("avsender")}, ${s("dato")},
              ${s("tekst")}, ${belop !== null && !isNaN(belop) ? belop : null}, ${s("beskrivelse")}, ${navn}, ${fil.type || null}, ${sti})
      on conflict (chat_id, melding_id, indeks) do update set belop = coalesce(excluded.belop, public.regnskap_meldingsbilag.belop),
        beskrivelse = coalesce(excluded.beskrivelse, public.regnskap_meldingsbilag.beskrivelse), sti = excluded.sti
      returning id`;
    return Response.json({ ok: true, id: rad.id });
  } catch (e) {
    return Response.json({ feil: (e as Error).message }, { status: 500 });
  }
});
