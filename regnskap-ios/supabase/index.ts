// Regnskap – Edge-funksjonen bak iPhone-appen Regnskap (foreningens Fiken på mobilen).
// Lesing av oversikten skjer med RPC-en public.regnskap_data() direkte fra appen.
// Her ligger det som trenger Fiken-nøkkelen eller filer:
//   dokument        – bilaget i Fiken-innboksen (PDF/bilde)
//   vedlegg         – et e-postvedlegg fra innsamlingen
//   send_til_innboks – laster et e-postvedlegg opp i Fiken-innboksen
//   bokfor_kjop     – bokfører et kjøp med bilaget (og fjerner bilaget fra Fiken-innboksen)
//   lag_faktura     – lager en ferdig faktura (ikke sendt)
//   send_faktura    – sender en faktura til kunden
//   ny_kontakt      – ny leverandør eller kunde
//   kjop_linjer     – linje-id-ene i et kjøp (til viderefakturering)
//   last_opp        – fil fra appen (base64) til Fiken-innboksen
//   finn_faktura    – nyeste faktura til en kunde med et gitt beløp (fakturanummer og API-id)
//   saldo           – saldoen på en konto i Fiken på en dato (til kontroll mot banksaldo)
//   krediter        – kreditnota for hele fakturaen (Oversikt → ubetalt faktura)
// Ingenting skjer uten at Tor har trykket på knappen i appen (og bekreftet der det ikke kan angres).
// Nøkkelen ligger i Vault (fiken_api_token) og hentes med fiken.token(). Ingen hemmeligheter i koden.
import postgres from "npm:postgres@3.4.5";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 3 });
const SUPA = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const FIKEN = "https://api.fiken.no/api/v2/companies/lokomotivpersonalets-forening-oslo";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, authorization, apikey",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (d: unknown, status = 200) =>
  new Response(JSON.stringify(d), { status, headers: { ...cors, "content-type": "application/json; charset=utf-8" } });
class Feil extends Error { constructor(m: string, public status = 400) { super(m); } }

// ---------- tilgang: samme regel som is_owner() i databasen ----------
const godkjent = new Map<string, number>();
async function sjekkTilgang(req: Request) {
  const jwt = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!jwt) throw new Feil("Ikke logget inn", 401);
  if ((godkjent.get(jwt) ?? 0) > Date.now()) return;
  const r = await fetch(`${SUPA}/auth/v1/user`, {
    headers: { Authorization: `Bearer ${jwt}`, apikey: req.headers.get("apikey") ?? SERVICE },
  });
  if (!r.ok) throw new Feil("Ikke logget inn", 401);
  const u = await r.json();
  const ok = await sql.begin(async (t) => {
    await t`select set_config('request.jwt.claims', ${JSON.stringify({ sub: u.id, app_metadata: u.app_metadata ?? {} })}, true)`;
    const [x] = await t`select public.is_owner() as ok`;
    return x?.ok === true;
  });
  if (!ok) throw new Feil("Ikke tilgang", 403);
  godkjent.set(jwt, Date.now() + 5 * 60 * 1000);
}

// ---------- Fiken ----------
let token: string | null = null;
async function fikenToken() {
  if (!token) {
    const [r] = await sql`select fiken.token() as t`;
    token = r?.t ?? null;
    if (!token) throw new Feil("Fiken-nøkkelen mangler i Vault", 500);
  }
  return token;
}
async function fiken(sti: string, init: RequestInit = {}) {
  const tok = await fikenToken();
  const url = sti.startsWith("http") ? sti : `${FIKEN}/${sti}`;
  const r = await fetch(url, { ...init, headers: { ...(init.headers ?? {}), Authorization: `Bearer ${tok}` } });
  if (!r.ok) {
    const tekst = await r.text();
    let melding = tekst.slice(0, 400);
    try {
      const j = JSON.parse(tekst);
      melding = j.error_description ?? j.message ?? j.errors?.map?.((e: any) => e.message ?? e).join("; ") ?? melding;
    } catch { /* ikke JSON */ }
    throw new Feil(`Fiken svarte ${r.status}: ${melding}`, 502);
  }
  return r;
}
const idFraLocation = (r: Response) => (r.headers.get("location") ?? "").split("/").pop() ?? null;

// ---------- filer ----------
async function hentDokument(documentId: number) {
  const [d] = await sql`select data->>'documentUrl' as url, filnavn, navn from fiken.innboks where document_id = ${documentId}`;
  if (!d?.url) throw new Feil("Fant ikke bilaget i Fiken-innboksen", 404);
  const r = await fiken(d.url);
  return { bytes: new Uint8Array(await r.arrayBuffer()), type: r.headers.get("content-type") ?? "application/octet-stream",
           filnavn: (d.filnavn || d.navn || `bilag-${documentId}`) as string };
}
async function hentVedlegg(id: number) {
  const [v] = await sql`select sti, filnavn, mime, epost_id from innsamling.vedlegg where id = ${id}`;
  if (!v?.sti) throw new Feil("Fant ikke vedlegget", 404);
  const r = await fetch(`${SUPA}/storage/v1/object/innsamling/${v.sti}`, {
    headers: { Authorization: `Bearer ${SERVICE}`, apikey: SERVICE },
  });
  if (!r.ok) throw new Feil("Kunne ikke hente vedlegget fra lageret", 502);
  return { bytes: new Uint8Array(await r.arrayBuffer()), type: (v.mime as string) || "application/octet-stream",
           filnavn: v.filnavn as string, epostId: v.epost_id as string };
}
async function lastOpp(sti: string, fil: { bytes: Uint8Array; type: string; filnavn: string }, felt: Record<string, string> = {}) {
  const fd = new FormData();
  for (const [k, v] of Object.entries(felt)) fd.append(k, v);
  fd.append("filename", fil.filnavn);
  fd.append("file", new Blob([fil.bytes], { type: fil.type }), fil.filnavn);
  return await fiken(sti, { method: "POST", body: fd });
}

// ---------- beløp ----------
const SATS: Record<string, number> = { HIGH: 0.25, MEDIUM: 0.15, LOW: 0.12, RAW_FISH: 0.1111 };
const ore = (kr: number) => Math.round(kr * 100);
function nettoFraBrutto(brutto: number, mva: string) {
  const s = SATS[mva] ?? 0;
  return Math.round(brutto / (1 + s));
}

// ---------- handlinger ----------
// Alt her skjer bare når Tor har sett forslaget i appen og trykket «Bokfør», «Lag faktura» eller «Send».

/** Bokfører et kjøp (leverandørfaktura eller kontantkjøp) med bilaget som vedlegg.
 *  Kom bilaget fra Fiken-innboksen, fjernes det derfra etterpå – slik Fiken selv gjør når et bilag brukes. */
async function bokforKjop(b: any) {
  if (!b.kontakt_id && !b.kontant) throw new Feil("Velg leverandør");
  if (!Array.isArray(b.linjer) || b.linjer.length === 0) throw new Feil("Mangler linjer");
  if (!b.dato) throw new Feil("Mangler dato");
  const lines = b.linjer.map((l: any) => {
    const gross = ore(Number(l.belop));
    const mva = l.mva || "NONE";
    const net = nettoFraBrutto(gross, mva);
    return { description: l.tekst ?? "", account: String(l.konto), vatType: mva, netPrice: net, vat: gross - net };
  });
  const betalt = !!b.kontant || !!b.betalt;
  const body: Record<string, unknown> = {
    date: b.dato,
    kind: b.kontant ? "cash_purchase" : "supplier",
    paid: betalt,
    currency: "NOK",
    lines,
  };
  if (!b.kontant) body.dueDate = b.forfall ?? b.dato;
  if (b.kontakt_id) body.supplierId = Number(b.kontakt_id);
  if (b.fakturanr) body.identifier = String(b.fakturanr);
  if (b.kid) body.kid = String(b.kid).replace(/\s/g, "");
  if (betalt) {
    if (!b.betalt_fra) throw new Feil("Velg konto det ble betalt fra");
    body.paymentAccount = String(b.betalt_fra);
    body.paymentDate = b.betalt_dato ?? b.dato;
  }
  // Hent bilaget før vi bokfører, så vi ikke bokfører uten vedlegg hvis filen ikke kan hentes
  const fil = b.document_id ? await hentDokument(Number(b.document_id))
            : b.vedlegg_id ? await hentVedlegg(Number(b.vedlegg_id)) : null;
  const r = await fiken("purchases", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
  const kjopId = idFraLocation(r);
  let vedlagt = false, merknad: string | null = null;
  if (fil && kjopId) {
    try {
      await lastOpp(`purchases/${kjopId}/attachments`, fil, { attachToSale: "true", attachToPayment: "false" });
      vedlagt = true;
    } catch (e) { merknad = `Kjøpet er bokført, men bilaget ble ikke lagt ved: ${(e as Error).message}`; }
  }
  if (vedlagt && b.document_id) {
    try { await fiken(`inbox/${Number(b.document_id)}`, { method: "DELETE" }); }
    catch { merknad = "Kjøpet er bokført med bilaget, men bilaget ligger fortsatt i Fiken-innboksen."; }
  }
  if (vedlagt && b.vedlegg_id) {
    await sql`insert into public.regnskap_sendt(vedlegg_id, epost_id, filnavn, svar) values (${Number(b.vedlegg_id)}, null, ${fil!.filnavn}, ${"bokført som kjøp " + kjopId})
              on conflict (vedlegg_id) do update set sendt_at = now(), svar = excluded.svar`;
  }
  await sql`select fiken.kjor()`;
  return { ok: true, kjop_id: kjopId, vedlagt, merknad };
}

/** Lager en ferdig faktura (via utkast + «Opprett faktura», slik Fiken gjør). Sendes ikke – det er egen handling. */
async function lagFaktura(b: any) {
  if (!b.kunde_id) throw new Feil("Velg kunde");
  if (!Array.isArray(b.linjer) || b.linjer.length === 0) throw new Feil("Mangler linjer");
  let bankkode: string | null = b.bankkonto ?? null;
  if (!bankkode) {
    // Samme bankkonto som på siste faktura (fakturaene har kontonummeret, utkastet trenger kontokoden)
    const [s] = await sql`select b.kontokode as k from fiken.salg s join fiken.bankkontoer b
                            on regexp_replace(b.kontonr, '[^0-9]', '', 'g') = regexp_replace(s.data->>'bankAccountNumber', '[^0-9]', '', 'g')
                          where s.data ? 'bankAccountNumber' order by s.utstedt desc limit 1`;
    bankkode = s?.k ?? null;
  }
  if (!bankkode) {
    const [k] = await sql`select kontokode from fiken.bankkontoer where not coalesce(inaktiv,false) and kontokode like '1920%' order by kontokode limit 1`;
    bankkode = k?.kontokode ?? null;
  }
  const body: Record<string, unknown> = {
    type: "invoice",
    issueDate: b.dato ?? new Date().toISOString().slice(0, 10),
    daysUntilDueDate: Number(b.dager_forfall ?? 14),
    customerId: Number(b.kunde_id),
    cash: false,
    currency: "NOK",
    lines: b.linjer.map((l: any) => {
      const x: Record<string, unknown> = {
        description: l.tekst ?? "",
        quantity: Number(l.antall ?? 1),
        unitPrice: ore(Number(l.enhetspris)),
        vatType: l.mva || "NONE",
      };
      if (l.konto) x.incomeAccount = String(l.konto);
      if (l.produkt_id) x.productId = Number(l.produkt_id);
      return x;
    }),
  };
  if (bankkode) body.bankAccountCode = bankkode;
  if (b.fakturatekst) body.invoiceText = b.fakturatekst;
  if (b.deres_ref) body.yourReference = b.deres_ref;
  if (b.var_ref) body.ourReference = b.var_ref;
  const r = await fiken("invoices/drafts", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
  const utkast = idFraLocation(r);
  if (!utkast) throw new Feil("Fiken ga ikke noe utkast tilbake", 502);
  const f = await fiken(`invoices/drafts/${utkast}/createInvoice`, { method: "POST" });
  const fakturaId = idFraLocation(f);
  await sql`select fiken.kjor()`;
  return { ok: true, faktura_id: fakturaId };
}

/** Sender en faktura til kunden (e-post/EHF, Fiken velger). */
async function sendFaktura(b: any) {
  if (!b.faktura_id) throw new Feil("Mangler faktura");
  // metode «email» brukes til påminnelser, så meldingen kommer fram (EHF har ingen melding)
  const metode = ["email", "ehf", "efaktura", "sms", "auto"].includes(b.metode) ? b.metode : "auto";
  const body: Record<string, unknown> = { invoiceId: Number(b.faktura_id), method: [metode], includeDocumentAttachments: true };
  if (b.epost) body.recipientEmail = String(b.epost);
  if (b.melding) body.message = String(b.melding);
  await fiken("invoices/send", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
  return { ok: true };
}

async function sendTilInnboks(b: any) {
  const id = Number(b.vedlegg_id);
  const [s] = await sql`select 1 from public.regnskap_sendt where vedlegg_id = ${id}`;
  if (s && !b.igjen) throw new Feil("Vedlegget er allerede sendt til Fiken");
  const fil = await hentVedlegg(id);
  const [e] = await sql`select emne, fra_navn from innsamling.epost where id = ${fil.epostId}`;
  await lastOpp("inbox", fil, { name: fil.filnavn, description: [e?.fra_navn, e?.emne].filter(Boolean).join(" – ").slice(0, 200) });
  await sql`insert into public.regnskap_sendt(vedlegg_id, epost_id, filnavn, svar) values (${id}, ${fil.epostId}, ${fil.filnavn}, 'sendt til innboksen')
            on conflict (vedlegg_id) do update set sendt_at = now(), svar = excluded.svar`;
  await sql`select fiken.kjor()`;
  return { ok: true };
}

/** Ny leverandør eller kunde i Fiken */
async function nyKontakt(b: any) {
  if (!b.navn) throw new Feil("Mangler navn");
  const body: Record<string, unknown> = { name: String(b.navn), customer: !!b.kunde, supplier: !!b.leverandor };
  const org = String(b.orgnr ?? "").replace(/\D/g, "");
  if (org.length === 9) body.organizationNumber = org;
  if (b.epost) body.email = String(b.epost);
  const r = await fiken("contacts", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
  const id = Number(idFraLocation(r));
  if (!id) throw new Feil("Fiken ga ingen kontakt tilbake", 502);
  await sql`insert into fiken.kontakter(contact_id, navn, orgnr, epost, kunde, leverandor, inaktiv)
            values (${id}, ${String(b.navn)}, ${org || null}, ${b.epost ?? null}, ${!!b.kunde}, ${!!b.leverandor}, false)
            on conflict (contact_id) do nothing`;
  return { ok: true, id };
}

/** Linje-id-ene i et bokført kjøp (trengs for viderefakturering via Fiken-nettsiden) */
async function kjopLinjer(b: any) {
  const r = await fiken(`purchases/${Number(b.kjop_id)}`);
  const k = await r.json();
  return { ok: true, linjer: (k.lines ?? []).map((l: any) => ({ id: l.lineId, belop: ((l.netPrice ?? 0) + (l.vat ?? 0)) / 100, tekst: l.description })) };
}

/** Laster opp en fil appen har laget (f.eks. kontingentarket som PDF) til Fiken-innboksen */
async function lastOppFil(b: any) {
  if (!b.navn || !b.base64) throw new Feil("Mangler fil");
  const bytes = Uint8Array.from(atob(String(b.base64)), (c) => c.charCodeAt(0));
  if (bytes.length > 15_000_000) throw new Feil("Filen er for stor");
  await lastOpp("inbox", { bytes, type: String(b.type || "application/pdf"), filnavn: String(b.navn) },
                { name: String(b.navn), description: String(b.beskrivelse ?? "").slice(0, 200) });
  return { ok: true };
}

/** Krediterer hele fakturaen (kreditnota i Fiken). Appen spør Tor først. */
async function krediter(b: any) {
  if (!b.faktura_id) throw new Feil("Mangler faktura");
  const body = {
    issueDate: new Date().toISOString().slice(0, 10),
    invoiceId: Number(b.faktura_id),
    creditNoteText: String(b.tekst ?? "").slice(0, 500) || undefined,
  };
  const r = await fiken("creditNotes/full", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
  await sql`select fiken.kjor()`;
  return { ok: true, kreditnota_id: idFraLocation(r) };
}

/** Finner fakturaen appen nettopp laget via Fiken-nettsiden (nyeste til kunden med samme beløp) */
async function finnFaktura(b: any) {
  const kunde = Number(b.kunde_id), belop = ore(Number(b.belop));
  const r = await fiken(`invoices?customerId=${kunde}&pageSize=100&issueDateGe=${new Date(Date.now() - 3 * 86400000).toISOString().slice(0, 10)}`);
  const liste = (await r.json()) as any[];
  const treff = liste.filter((f) => Math.abs(Number(f.gross ?? 0) - belop) <= 1).sort((a, c) => Number(c.invoiceNumber) - Number(a.invoiceNumber))[0];
  if (!treff) throw new Feil("Fant ikke fakturaen i Fiken", 404);
  await sql`select fiken.kjor()`;
  return { ok: true, fakturanr: treff.invoiceNumber, faktura_id: treff.invoiceId };
}

/** Saldoen på en konto (f.eks. 1920:10001) i Fiken ved slutten av en dato, i kroner */
async function saldo(b: any) {
  const kode = String(b.kontokode ?? "");
  const dato = String(b.dato ?? "");
  if (!/^\d{4}(:\d+)?$/.test(kode) || !/^\d{4}-\d{2}-\d{2}$/.test(dato)) throw new Feil("Mangler konto eller dato");
  const r = await fiken(`accountBalances/${encodeURIComponent(kode)}?date=${dato}`);
  const j = await r.json();
  return { ok: true, konto: j.code, navn: j.name, saldo: Number(j.balance ?? 0) / 100 };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  try {
    await sjekkTilgang(req);
    const handling = new URL(req.url).pathname.split("/").filter(Boolean).pop();
    const b = req.method === "POST" ? await req.json().catch(() => ({})) : {};
    switch (handling) {
      case "dokument": {
        const f = await hentDokument(Number(b.document_id));
        return new Response(f.bytes, { headers: { ...cors, "content-type": f.type, "x-filnavn": encodeURIComponent(f.filnavn) } });
      }
      case "vedlegg": {
        const f = await hentVedlegg(Number(b.id));
        return new Response(f.bytes, { headers: { ...cors, "content-type": f.type, "x-filnavn": encodeURIComponent(f.filnavn) } });
      }
      case "send_til_innboks": return json(await sendTilInnboks(b));
      case "bokfor_kjop": return json(await bokforKjop(b));
      case "lag_faktura": return json(await lagFaktura(b));
      case "send_faktura": return json(await sendFaktura(b));
      case "ny_kontakt": return json(await nyKontakt(b));
      case "kjop_linjer": return json(await kjopLinjer(b));
      case "last_opp": return json(await lastOppFil(b));
      case "finn_faktura": return json(await finnFaktura(b));
      case "saldo": return json(await saldo(b));
      case "krediter": return json(await krediter(b));
      case "oppdater": { await sql`select fiken.kjor()`; return json({ ok: true }); }
      default: throw new Feil("Ukjent handling", 404);
    }
  } catch (e) {
    const f = e instanceof Feil ? e : new Feil((e as Error).message ?? "Ukjent feil", 500);
    return json({ feil: f.message }, f.status);
  }
});
