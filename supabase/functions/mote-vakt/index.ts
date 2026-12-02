// Edge-funksjonen «mote-vakt» i Supabase-prosjektet gjoreliste (verify_jwt = false – gjør egen innlogging).
// «Claude følger med» i Møter: tar det som nettopp ble sagt i et møte, finner påstander som kan sjekkes,
// søker i Tors arkiv (SQL-funksjonen mote_arkiv_sok) og gir lapper der noe ikke stemmer eller er ulikt.
// Haiku 5.5 vakter (billig), Sonnet 5.5 sjekker funnene før Tor ser dem.
//
//   POST /mote-vakt  { tekst, mote_id?, sak?, sonnet? }
//   → { lapper: [{ pastand, status, lapp, forklaring, kilde }], pastander, vurderinger, utdrag, usd }
//
// Innlogging: Tors Supabase-innlogging (is_owner()) eller x-mote-nokkel (som funksjonen «mote»).
// Kopi av det som er deployet. Endrer du den her, deploy på nytt med deploy_edge_function.
import { createClient, SupabaseClient } from "npm:@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-mote-nokkel",
};
const svar = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const HAIKU = "claude-haiku-5-5", SONNET = "claude-sonnet-5-5";
const PRIS: Record<string, [number, number]> = { [HAIKU]: [0.10, 0.50], [SONNET]: [2, 10] };

// deno-lint-ignore no-explicit-any
async function claude(modell: string, system: string, melding: string, verktoy: any, forbruk: { usd: number }): Promise<any> {
  const nokkel = Deno.env.get("ANTHROPIC_API_KEY");
  if (!nokkel) throw new Error("ANTHROPIC_API_KEY mangler");
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": nokkel, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({ model: modell, max_tokens: 2000, system, tools: [verktoy], tool_choice: { type: "auto" },
      messages: [{ role: "user", content: melding }] }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(`Claude ${r.status}: ${JSON.stringify(j).slice(0, 300)}`);
  const p = PRIS[modell], u = j.usage ?? {};
  const inn = (u.input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0) * 1.25 + (u.cache_read_input_tokens ?? 0) * 0.1;
  forbruk.usd += (inn * p[0] + (u.output_tokens ?? 0) * p[1]) / 1e6;
  // deno-lint-ignore no-explicit-any
  return j.content.find((c: any) => c.type === "tool_use")?.input ?? {};
}

const FINN = `Du lytter på et møte i fagforening/politikk for Tor. Du får det som nettopp ble sagt (automatisk transkripsjon, kan ha feilhørte ord).
Plukk ut påstander som kan sjekkes mot tidligere møter og dokumenter: tall og beløp, datoer, vedtak («vi har vedtatt», «det har vi aldri»), hvem som har gjort hva, og hva organisasjonen har ment før. Ikke meninger, høflighet eller prat.
For hver påstand: gi 3–6 søkeord på norsk bokmål i grunnform, med både sammensatte ord og delene (f.eks. «vedlikeholdsetterslep», «etterslep», «vedlikehold»).
Høyst 4 påstander. Ingen påstander er et helt vanlig svar. Bruk verktøyet «pastander».`;
const FINN_V = { name: "pastander", description: "Påstander som kan sjekkes", input_schema: { type: "object", properties: {
  pastander: { type: "array", items: { type: "object", properties: {
    pastand: { type: "string", description: "Påstanden, kort og presist, med tall" },
    hvem: { type: "string", description: "Hvem som sa det, hvis det går fram" },
    sokeord: { type: "array", items: { type: "string" } } }, required: ["pastand", "sokeord"] } } }, required: ["pastander"] } };

const SJEKK = `Du hjelper Tor å oppdage feil i det som sies i et møte. Du får påstander fra møtet og utdrag fra Tors eget arkiv (tidligere møter, vedtak, hans egne notater markert TORS NOTAT, dokumenter og referater).
Tor er med i flere organisasjoner: NLF (Norsk Lokomotivmannsforbund) og Osloforeningen (Lokomotivpersonalets Forening Oslo, lokallag i NLF), LO (regionrådene) og SV (Lillestrøm SV, Akershus SV, Landsstyret). Hvert utdrag er merket med organet det kommer fra, og møtet nå har sitt organ.
- «Vi», «organisasjonen» og «forbundet» i møtet betyr organisasjonen møtet hører til. Det en annen organisasjon har sagt eller vedtatt, er ikke det samme – det bekrefter eller motsier ikke hva denne organisasjonen har gjort.
- Fakta (tall, datoer, hendelser) gjelder uansett hvor de står, og kan brukes på tvers. Tor tar gjerne med seg innspill mellom NLF og SV.
- Bruker du et utdrag fra en annen organisasjon, si hvilken i lappen (f.eks. «I SV: …»).
Vurder hver påstand bare mot utdragene:
- «motsier»: et utdrag sier klart noe annet om det samme (annet tall, annen dato, motsatt vedtak).
- «ulikt»: arkivet har et annet tall eller en annen opplysning om samme tema, men det kan ha en forklaring (ulike år, definisjoner, avgrensning). Tor vil vite om det: si kort hva som kan forklare forskjellen.
- «stemmer»: et utdrag bekrefter påstanden.
- «ukjent»: ellers.
Lappen er det Tor ser i referatet midt i møtet: én til to korte setninger, med begge tallene/opplysningene og hvor hans står (f.eks. «Ronny: 130 mrd. Ditt notat fra FU 12. nov: 200 mrd. Kan være ulike år.»). Norsk bokmål. Bruk verktøyet «vurdering».`;
const SJEKK_V = { name: "vurdering", description: "Vurdering av hver påstand", input_schema: { type: "object", properties: {
  vurderinger: { type: "array", items: { type: "object", properties: {
    nr: { type: "integer" }, status: { type: "string", enum: ["motsier", "ulikt", "stemmer", "ukjent"] },
    forklaring: { type: "string" }, kilde_nr: { type: "integer", description: "Nummeret på utdraget det bygger på" },
    lapp: { type: "string" } }, required: ["nr", "status"] } } }, required: ["vurderinger"] } };

// deno-lint-ignore no-explicit-any
const vis = (x: any) => x.status === "motsier" || x.status === "ulikt";

async function vakt(db: SupabaseClient, inn: { tekst: string; mote_id?: string; sak?: string; sonnet?: boolean }) {
  const forbruk = { usd: 0 };
  let moteNa = "";
  if (inn.mote_id) {
    const { data: m } = await db.from("mote_moter").select("tittel,organ,start").eq("id", inn.mote_id).maybeSingle();
    if (m) moteNa = `MØTET NÅ: ${m.tittel} · organ: ${m.organ} · ${String(m.start ?? "").slice(0, 10)}\n`;
  }
  const f = await claude(HAIKU, FINN, moteNa + (inn.sak ? `Saken nå: ${inn.sak}\n\n` : "") + `Nettopp sagt:\n${inn.tekst}`, FINN_V, forbruk);
  const pastander = (f.pastander ?? []).slice(0, 4);
  if (!pastander.length) return { lapper: [], pastander: [], usd: forbruk.usd };

  const utdrag: { nr: number; kilde: string; tittel: string; organ: string; dato: string; tekst: string }[] = [];
  for (const p of pastander) {
    const { data } = await db.rpc("mote_arkiv_sok", { ord: p.sokeord, unntatt: inn.mote_id ?? null, n: 5 });
    for (const d of data ?? []) {
      if (utdrag.some((u) => u.tittel === d.tittel && u.tekst === d.tekst)) continue;
      utdrag.push({ nr: utdrag.length + 1, kilde: d.kilde, tittel: d.tittel, organ: d.organ ?? "ukjent organ", dato: String(d.dato ?? "").slice(0, 10), tekst: d.tekst });
    }
  }
  if (!utdrag.length) return { lapper: [], pastander, utdrag: 0, usd: forbruk.usd };

  // deno-lint-ignore no-explicit-any
  const melding = moteNa + "PÅSTANDER FRA MØTET:\n" + pastander.map((p: any, i: number) => `${i + 1}. ${p.pastand}${p.hvem ? ` (${p.hvem})` : ""}`).join("\n") +
    "\n\nUTDRAG FRA TORS ARKIV:\n" + utdrag.map((u) => `[${u.nr}] ${u.kilde} · ${u.organ} · ${u.tittel} · ${u.dato}\n${u.tekst}`).join("\n\n");
  const v = await claude(HAIKU, SJEKK, melding, SJEKK_V, forbruk);
  let kandidater = (v.vurderinger ?? []).filter(vis);
  let sonnet = null;
  if (kandidater.length && inn.sonnet !== false) {
    // Andre kontroll: bare påstandene Haiku flagget, og bare utdragene de bygger på
    // deno-lint-ignore no-explicit-any
    const nr = new Set(kandidater.map((k: any) => k.nr));
    // deno-lint-ignore no-explicit-any
    const kilder = new Set(kandidater.map((k: any) => k.kilde_nr));
    const kort = moteNa + "PÅSTANDER FRA MØTET:\n" + pastander.map((p: any, i: number) => nr.has(i + 1) ? `${i + 1}. ${p.pastand}${p.hvem ? ` (${p.hvem})` : ""}` : "").filter(Boolean).join("\n") +
      "\n\nUTDRAG FRA TORS ARKIV:\n" + utdrag.filter((u) => kilder.has(u.nr)).map((u) => `[${u.nr}] ${u.kilde} · ${u.organ} · ${u.tittel} · ${u.dato}\n${u.tekst}`).join("\n\n");
    sonnet = await claude(SONNET, SJEKK + "\nDu er andre kontroll. Fjern det som bygger på feil lesing av utdragene eller handler om noe annet. Behold «ulikt» når tallene faktisk er ulike.", kort, SJEKK_V, forbruk);
    kandidater = (sonnet.vurderinger ?? []).filter(vis);
  }
  // deno-lint-ignore no-explicit-any
  const lapper = kandidater.map((k: any) => {
    const u = utdrag.find((x) => x.nr === k.kilde_nr);
    return { pastand: pastander[k.nr - 1]?.pastand, status: k.status, lapp: k.lapp ?? k.forklaring, forklaring: k.forklaring,
      kilde: u ? { type: u.kilde, tittel: u.tittel, organ: u.organ, dato: u.dato, utdrag: u.tekst } : null };
  });
  return { lapper, pastander, haiku: v.vurderinger, sonnet: sonnet?.vurderinger ?? null, utdrag: utdrag.length, usd: Number(forbruk.usd.toFixed(5)) };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const db = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  try {
    const nokkel = req.headers.get("x-mote-nokkel");
    let ok = false;
    if (nokkel) {
      const { data } = await db.rpc("mote_nokkel_ok", { t: nokkel });
      ok = data === true;
    } else {
      const bruker = createClient(URL_, Deno.env.get("SUPABASE_ANON_KEY")!, {
        global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } }, auth: { persistSession: false },
      });
      const { data } = await bruker.rpc("is_owner");
      ok = data === true;
    }
    if (!ok) return svar(403, { feil: "Bare for Tor" });
    const inn = await req.json().catch(() => ({}));
    if (!inn.tekst) return svar(400, { feil: "Mangler tekst" });
    return svar(200, await vakt(db, inn));
  } catch (e) {
    console.error(e);
    return svar(500, { feil: String((e as Error).message ?? e) });
  }
});
