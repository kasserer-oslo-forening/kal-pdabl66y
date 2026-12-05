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
import postgres from "npm:postgres@3.4.5";
import { createClient } from "npm:@supabase/supabase-js@2";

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

const trygt = (s: string) => s.replace(/[æÆ]/g, "ae").replace(/[øØ]/g, "o").replace(/[åÅ]/g, "a")
  .normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[^A-Za-z0-9._ -]/g, "_").slice(-80) || "fil";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  const handling = new URL(req.url).pathname.split("/").filter(Boolean).pop();
  if (handling === "fil" || handling === "til-fiken") {
    try {
      if (!(await erTor(req))) return Response.json({ feil: "Ikke tilgang" }, { status: 403, headers: cors });
      const inn = await req.json().catch(() => ({}));
      const { b, bytes } = await hentFil(Number(inn.id));
      if (handling === "fil") {
        return new Response(bytes, { headers: { ...cors, "content-type": b.mime || "application/octet-stream", "x-filnavn": encodeURIComponent(b.filnavn ?? "bilag") } });
      }
      const [t] = await sql`select fiken.token() as t`;
      const fd = new FormData();
      const navn = b.filnavn || "bilag";
      const beskrivelse = [b.avsender, b.chat, b.beskrivelse].filter(Boolean).join(" – ").slice(0, 200);
      fd.append("name", navn); fd.append("description", beskrivelse); fd.append("filename", navn);
      fd.append("file", new Blob([bytes], { type: b.mime || "application/octet-stream" }), navn);
      const r = await fetch(`${FIKEN}/inbox`, { method: "POST", headers: { Authorization: `Bearer ${t.t}` }, body: fd });
      if (!r.ok) throw new Error(`Fiken svarte ${r.status}: ${(await r.text()).slice(0, 300)}`);
      await sql`update public.regnskap_meldingsbilag set sendt_fiken = now() where id = ${b.id}`;
      await sql`select fiken.kjor()`;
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
