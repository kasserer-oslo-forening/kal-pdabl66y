// Edge-funksjonen «mote» i Supabase-prosjektet gjoreliste (verify_jwt = false – gjør egen innlogging).
// Kopi av det som er deployet. Endrer du den her, deploy på nytt med deploy_edge_function.
//
// Møte-appen (mote-ios) og Claude-kjøringene bruker den til:
//   POST /mote/last-opp  { filnavn, mime, base64, mote_id?, rolle?, kilde?, avsender?, mottatt?, tekst_md?, tolk? }
//        Lagrer originalen i bøtta «mote», henter ut teksten og legger dokumentet i kø (api: true = tolk med API-et).
//   POST /mote/tolk      { dokument_id, mote_id?, api? }  Uten api: legger dokumentet i kø (status «ny», tekst hentet ut) for
//        Claude-kjøringene på abonnementet. Med api: true leser Sonnet det med API-nøkkelen (koster credits).
//   POST /mote/forinn    { dokument_id, resultat, mote_id? }  Fører inn et ferdig tolket resultat (fra en Claude-kjøring).
//   POST /mote/spor      { sporsmal, mote_id?, sak_id? }  KI-svar med møtet, saken og historikken som grunnlag.
//   POST /mote/vakt      Første utgave av «Claude følger med». Bruk Edge-funksjonen mote-vakt i stedet.
//
// Innlogging: Tors Supabase-innlogging (is_owner()) eller x-mote-nokkel (vault «mote_nokkel», brukes av SQL-funksjonen
// public.mote_send). Claude-nøkkelen ligger i ANTHROPIC_API_KEY (betalt per bruk, små beløp).
import { createClient, SupabaseClient } from "npm:@supabase/supabase-js@2";
import { extractText, getDocumentProxy } from "npm:unpdf@0.12.1";
import mammoth from "npm:mammoth@1.8.0";
import { Buffer } from "node:buffer";

const MODELL = "claude-sonnet-5-5";
const URL_ = Deno.env.get("SUPABASE_URL")!;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-mote-nokkel",
};
const svar = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

// deno-lint-ignore no-explicit-any
declare const EdgeRuntime: any;
const iBakgrunnen = (p: Promise<unknown>) => {
  try { EdgeRuntime.waitUntil(p); } catch { /* lokal kjøring */ }
};

// Kostnad per million tokens (USD), for å kunne vise hva «Claude følger med» koster
const PRIS: Record<string, [number, number]> = { "claude-haiku-5-5": [0.10, 0.50], "claude-sonnet-5-5": [2, 10] };
let forbruk = { usd: 0, inn: 0, ut: 0 };

async function claude(system: string, melding: string, verktoy?: unknown, maks = 8000, modell = MODELL): Promise<any> {
  const nokkel = Deno.env.get("ANTHROPIC_API_KEY");
  if (!nokkel) throw new Error("Claude er ikke satt opp (ANTHROPIC_API_KEY mangler)");
  const body: Record<string, unknown> = {
    model: modell, max_tokens: maks, system,
    messages: [{ role: "user", content: melding }],
  };
  if (verktoy) {
    body.tools = [verktoy];
    // Sonnet 5.5 støtter ikke tvunget verktøyvalg; «auto» + systemprompten gir verktøykallet.
    body.tool_choice = { type: "auto" };
  }
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": nokkel, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(`Claude ${r.status}: ${JSON.stringify(j).slice(0, 300)}`);
  const p = PRIS[modell] ?? [2, 10], u = j.usage ?? {};
  const inn = (u.input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0) * 1.25 + (u.cache_read_input_tokens ?? 0) * 0.1;
  forbruk = { usd: forbruk.usd + (inn * p[0] + (u.output_tokens ?? 0) * p[1]) / 1e6, inn: forbruk.inn + inn, ut: forbruk.ut + (u.output_tokens ?? 0) };
  if (verktoy) {
    const inn = j.content.find((c: { type: string }) => c.type === "tool_use")?.input;
    if (!inn) throw new Error("Claude svarte uten verktøyet");
    return inn;
  }
  return j.content.filter((c: { type: string }) => c.type === "text").map((c: { text: string }) => c.text).join("\n");
}

// ---------- Tekst fra filer ----------
async function tekstFraFil(bytes: Uint8Array, mime: string, filnavn: string): Promise<string> {
  const navn = filnavn.toLowerCase();
  if (mime.includes("pdf") || navn.endsWith(".pdf")) {
    const pdf = await getDocumentProxy(bytes);
    const { text } = await extractText(pdf, { mergePages: false });
    return (text as string[]).map((s, i) => `\n\n<!-- side ${i + 1} -->\n\n${s}`).join("").trim();
  }
  if (mime.includes("wordprocessingml") || navn.endsWith(".docx")) {
    const r = await mammoth.convertToHtml({ buffer: Buffer.from(bytes) });
    return htmlTilMarkdown(r.value);
  }
  if (mime.startsWith("text/") || navn.endsWith(".txt") || navn.endsWith(".md")) {
    return new TextDecoder().decode(bytes);
  }
  if (mime.includes("html") || navn.endsWith(".html") || navn.endsWith(".htm")) {
    return htmlTilMarkdown(new TextDecoder().decode(bytes));
  }
  return "";
}

function htmlTilMarkdown(h: string): string {
  return h
    .replace(/<h1[^>]*>/g, "\n\n# ").replace(/<h2[^>]*>/g, "\n\n## ").replace(/<h3[^>]*>/g, "\n\n### ")
    .replace(/<\/h[1-6]>/g, "\n\n")
    .replace(/<(strong|b)>/g, "**").replace(/<\/(strong|b)>/g, "**")
    .replace(/<(em|i)>/g, "*").replace(/<\/(em|i)>/g, "*")
    .replace(/<li[^>]*>/g, "\n- ").replace(/<\/li>/g, "")
    .replace(/<\/(ul|ol|table)>/g, "\n\n").replace(/<(p|div|tr|ul|ol|table)[\s>]/g, "\n\n$&")
    .replace(/<\/(p|div|tr)>/g, "\n\n").replace(/<br\s*\/?>/g, "\n")
    .replace(/<\/t[dh]>/g, "  ").replace(/<[^>]+>/g, "")
    .replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&nbsp;/g, " ")
    .replace(/\*\*\s*\*\*/g, "").replace(/[ \t]+\n/g, "\n").replace(/\n{3,}/g, "\n\n").trim();
}

const norm = (s: string) => s.toLowerCase().replace(/[*#_>\-–—:.,()«»"]/g, " ").replace(/\s+/g, " ").trim();

/** Finner der en sak starter i teksten ut fra de første ordene Claude oppga. */
function finnStart(tekst: string, start: string, fra: number): number {
  if (!start) return -1;
  const ord = norm(start).split(" ").filter(Boolean).slice(0, 8);
  // bygg et regex som tåler formatering mellom ordene
  for (let n = ord.length; n >= Math.min(3, ord.length); n--) {
    const re = new RegExp(ord.slice(0, n).map((o) => o.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("[^\\p{L}\\p{N}]+"), "iu");
    const del = tekst.slice(fra);
    const m = del.match(re);
    if (m && m.index !== undefined) {
      // gå tilbake til starten av linja
      const abs = fra + m.index;
      const linje = tekst.lastIndexOf("\n", abs);
      return linje < fra ? abs : linje + 1;
    }
  }
  return -1;
}

// ---------- Tolking av sakspapirer ----------
const TOLK_SYSTEM = `Du er sekretæren til Tor Sparhell. Tor er kasserer i Lokomotivpersonalets Forening Oslo (NLF), sitter i styret og forretningsutvalget (FU),
i LO-regionrådene i Oslo og Akershus, og har verv i SV. Han får sakspapirer til møter og vil ha dem lettleste på mobilen.
Du får teksten i et dokument som er sendt i forbindelse med et møte (innkalling, saksliste, sakspapirer, tilleggspapirer, endringer eller protokoll),
og lista over møtene og sakene som allerede finnes. Svar bare med verktøyet «dokument».
Regler:
- Finn hvilket møte dokumentet hører til. Bruk et eksisterende møte når organ og dato passer (også når dokumentet er ettersendt eller er protokollen).
  Ellers: lag nytt møte med tittel (kort, f.eks. «Styremøte 9-2026» eller «Regionråd Oslo»), organ (f.eks. «Styret, Osloforeningen», «FU, Osloforeningen»,
  «LO regionråd Oslo», «NLF representantskap», «Fylkesstyret, Akershus SV», «AU, Akershus SV», «Styret, Lillestrøm SV», «Landsstyret, SV»,
  «Nominasjonsmøte, Akershus SV», «Representantskapet, Akershus SV», «Lokallagsledersamling, Akershus SV»), nummer, start (ÅÅÅÅ-MM-DDTHH:MM, norsk tid) og sted.
- rolle: innkalling | saksliste | sakspapir | vedlegg | tillegg | endring | protokoll | annet.
- saker: én per sak i dokumentet, i rekkefølge. nr nøyaktig som det står (f.eks. «84/26» eller «26/03»). tittel uten nummer.
  start_tekst: de første 6–10 ordene der saken begynner i selve saksframstillingen (ikke i innholdsfortegnelsen/sakslista øverst), ordrett.
  type: vedtak (skal fattes vedtak), orientering, diskusjon, valg, eventuelt eller annet.
  forslag: forslag til vedtak/innstilling ordrett hvis det står. vedtak: bare hvis dokumentet er en protokoll og vedtaket står der, ordrett.
  utfall: bare for protokoll/referat: 1–2 korte setninger om hva som skjedde med saken i møtet (hva som ble bestemt, hvem som fikk ansvar, eller «Orientering tatt til etterretning»).
  sammendrag: 1–3 korte setninger på norsk om hva saken gjelder og hva Tor må ta stilling til. Ikke gjenta tittelen.
  endring: «ny» hvis saken ikke finnes i møtet fra før, «uendret» hvis den finnes og dokumentet ikke tilfører noe, «tillegg» hvis dokumentet gir mer
  informasjon om en eksisterende sak, «endret» hvis saksliste/forslag er endret, «trukket» hvis saken er trukket/utsatt. endring_tekst: hva som er nytt, kort.
  eksisterende_sak_id: id-en hvis saken finnes fra før.
- videre: når dokumentet sier at saken er utsatt, ikke ferdigbehandlet eller skal behandles (på nytt) i et senere møte, oppgi det møtet:
  dato (ÅÅÅÅ-MM-DD, første dag), organ (samme form som over; utelat hvis det er samme organ) og tittel. Saken blir da også lagt inn i det møtet,
  koblet til saken her, så dokumentene og historikken vises begge steder. Ikke bruk vedtak for slike saker; skriv det i utfall.
  Kommer et dokument etter møtet om en sak som er utsatt til et senere møte, hører det til det senere møtet (saken finnes der).
- Er dokumentet bare et vedlegg til én sak, legg det som én sak med samme nr/tittel og endring «tillegg».
- mote.tidsplan: hvis dokumentet har et program eller en dagsorden med klokkeslett: ett punkt per klokkeslett, i rekkefølge, med tid (ÅÅÅÅ-MM-DDTHH:MM, norsk tid,
  riktig dag for flerdagersmøter), tekst (kort), type (sak, pause, maltid for lunsj/middag/frokost, slutt for «slutt dag 1» o.l.) og saker (nr på sakene i sakslista punktet gjelder).
  Ingen klokkeslett i dokumentet: la tidsplan være tom.
- dokument_sammendrag: 1–2 setninger om hva dokumentet er.
- Ikke finn på noe. Står det ikke, la feltet være tomt.`;

const TOLK_VERKTOY = {
  name: "dokument",
  description: "Strukturen i dokumentet.",
  input_schema: {
    type: "object",
    properties: {
      mote: {
        type: "object",
        properties: {
          eksisterende_id: { type: "string" },
          tittel: { type: "string" }, organ: { type: "string" }, nummer: { type: "string" },
          start: { type: "string" }, slutt: { type: "string" }, sted: { type: "string" },
          avholdt: { type: "boolean", description: "true når dokumentet viser at møtet er holdt (protokoll)" },
          tidsplan: { type: "array", description: "Programmet med klokkeslett, hvis dokumentet har det", items: { type: "object", properties: {
            tid: { type: "string" }, tekst: { type: "string" }, type: { type: "string", enum: ["sak", "pause", "maltid", "slutt"] },
            saker: { type: "array", items: { type: "string" } } }, required: ["tid", "tekst"] } },
        },
      },
      rolle: { type: "string", enum: ["innkalling", "saksliste", "sakspapir", "vedlegg", "tillegg", "endring", "protokoll", "annet"] },
      dokument_sammendrag: { type: "string" },
      saker: {
        type: "array",
        items: {
          type: "object",
          properties: {
            nr: { type: "string" }, tittel: { type: "string" }, start_tekst: { type: "string" },
            type: { type: "string", enum: ["vedtak", "orientering", "diskusjon", "valg", "eventuelt", "annet"] },
            forslag: { type: "string" }, vedtak: { type: "string" }, utfall: { type: "string" }, sammendrag: { type: "string" },
            endring: { type: "string", enum: ["ny", "uendret", "tillegg", "endret", "trukket"] },
            endring_tekst: { type: "string" }, eksisterende_sak_id: { type: "string" },
            videre: { type: "object", description: "Møtet saken er utsatt/sendt videre til", properties: {
              dato: { type: "string" }, organ: { type: "string" }, tittel: { type: "string" } } },
          },
          required: ["tittel", "endring"],
        },
      },
    },
    required: ["mote", "rolle", "saker"],
  },
};

async function tolk(db: SupabaseClient, dokumentId: string, moteId?: string) {
  const { data: dok } = await db.from("mote_dokumenter").select("*").eq("id", dokumentId).single();
  if (!dok) throw new Error("Fant ikke dokumentet");
  await db.from("mote_dokumenter").update({ status: "behandles", feil: null }).eq("id", dokumentId);
  try {
    let tekst: string = dok.tekst_md ?? "";
    if (!tekst && dok.sti) {
      const { data: fil, error } = await db.storage.from("mote").download(dok.sti);
      if (error) throw error;
      tekst = await tekstFraFil(new Uint8Array(await fil.arrayBuffer()), dok.mime ?? "", dok.filnavn);
      await db.from("mote_dokumenter").update({ tekst_md: tekst }).eq("id", dokumentId);
    }
    if (tekst.replace(/\s/g, "").length < 40) throw new Error("Fant ingen tekst i dokumentet (skannet PDF eller bilde?)");

    // Kandidatmøter: fra 45 dager før dokumentet kom til 180 dager etter
    const mott = new Date(dok.mottatt ?? Date.now()).getTime();
    const fra = new Date(mott - 45 * 864e5).toISOString();
    const til = new Date(mott + 180 * 864e5).toISOString();
    let q = db.from("mote_moter").select("id,tittel,organ,nummer,start,sted,status").order("start", { ascending: true });
    q = moteId ? q.eq("id", moteId) : q.or(`and(start.gte.${fra},start.lte.${til}),start.is.null`);
    const { data: moter } = await q.limit(60);
    const ids = (moter ?? []).map((m) => m.id);
    const { data: saker } = ids.length
      ? await db.from("mote_saker").select("id,mote_id,nr,tittel,forslag").in("mote_id", ids).order("rekkefolge")
      : { data: [] };
    const oversikt = (moter ?? []).map((m) =>
      `- møte ${m.id}: ${m.tittel} | ${m.organ} | ${m.start ?? "ukjent dato"} | ${m.sted ?? ""}\n` +
      (saker ?? []).filter((s) => s.mote_id === m.id).map((s) => `    · sak ${s.id}: ${s.nr ?? ""} ${s.tittel}`).join("\n")
    ).join("\n");

    const melding = `${moteId ? "Dokumentet hører til møtet under (bruk det).\n" : ""}Møter som finnes:\n${oversikt || "(ingen)"}

Dokument: ${dok.filnavn}
Fra: ${dok.avsender ?? ""}  Mottatt: ${dok.mottatt}
${dok.kontekst ? `E-posten dokumentet kom med:\n${String(dok.kontekst).slice(0, 4000)}\n` : ""}Tekst:
${tekst.slice(0, 120000)}`;
    const r = await claude(TOLK_SYSTEM, melding, TOLK_VERKTOY, 12000);
    await forInn(db, dok, tekst, r, moteId);
  } catch (e) {
    await db.from("mote_dokumenter").update({ status: "feilet", feil: String((e as Error).message ?? e) }).eq("id", dokumentId);
    throw e;
  }
}

// deno-lint-ignore no-explicit-any
async function forInn(db: SupabaseClient, dok: any, tekst: string, r: any, moteId?: string) {
  // 1. Møtet
  let mid = moteId || r.mote?.eksisterende_id || "";
  if (mid) {
    const { data } = await db.from("mote_moter").select("id").eq("id", mid).maybeSingle();
    if (!data) mid = "";
  }
  const m = r.mote ?? {};
  const tid = (s?: string) => (s && /^\d{4}-\d{2}-\d{2}/.test(s) ? new Date(s.length <= 10 ? `${s}T12:00:00+01:00` : (/[zZ]|[+-]\d\d:?\d\d$/.test(s) ? s : `${s}+01:00`)).toISOString() : null);
  if (!mid) {
    const { data, error } = await db.from("mote_moter").insert({
      tittel: m.tittel || dok.filnavn, organ: m.organ ?? "", nummer: m.nummer || null,
      start: tid(m.start), slutt: tid(m.slutt), sted: m.sted || null, kilde: dok.kilde,
      status: m.avholdt ? "avholdt" : "kommende",
    }).select("id").single();
    if (error) throw error;
    mid = data.id;
  } else {
    const opp: Record<string, unknown> = {};
    if (m.avholdt || r.rolle === "protokoll") opp.status = "avholdt";
    if (m.sted) opp.sted = m.sted;
    if (Object.keys(opp).length) await db.from("mote_moter").update(opp).eq("id", mid);
  }
  // Programmet med klokkeslett (tidsplan)
  if (Array.isArray(m.tidsplan) && m.tidsplan.length) {
    // deno-lint-ignore no-explicit-any
    const plan = m.tidsplan.map((p: any) => ({ tid: tid(p.tid), tekst: p.tekst, type: p.type ?? "sak", saker: p.saker ?? [] })).filter((p: any) => p.tid);
    if (plan.length) await db.from("mote_moter").update({ tidsplan: plan }).eq("id", mid);
  }

  // 2. Sakene – skjær ut teksten for hver sak
  const saker = (r.saker ?? []) as any[];
  const starter: number[] = [];
  let pos = 0;
  for (const s of saker) {
    const i = finnStart(tekst, s.start_tekst ?? `${s.nr ?? ""} ${s.tittel ?? ""}`, pos);
    starter.push(i);
    if (i >= 0) pos = i + 10;
  }
  const { data: finnes } = await db.from("mote_saker").select("*").eq("mote_id", mid).order("rekkefolge");
  let maksRekke = Math.max(0, ...(finnes ?? []).map((s) => s.rekkefolge));
  const idag = new Date().toISOString().slice(0, 10);

  for (let k = 0; k < saker.length; k++) {
    const s = saker[k];
    let neste = -1;
    for (let j = k + 1; j < saker.length; j++) if (starter[j] > starter[k]) { neste = starter[j]; break; }
    let slutt = neste > 0 ? neste : tekst.length;
    if (starter[k] >= 0) {
      // Vern mot at en sak tar med seg neste sak når den ikke ble funnet: stopp ved neste linje som starter med «Sak NN/NN».
      const m = tekst.slice(starter[k] + 12, slutt).match(/(^|\n)[ \t>*#-]*Sak\s+\d{1,3}\s*\/\s*\d{2}\b/i);
      if (m && m.index !== undefined) slutt = starter[k] + 12 + m.index;
    }
    const utdrag = starter[k] >= 0 ? tekst.slice(starter[k], slutt).trim() : "";
    const eks = (finnes ?? []).find((f) =>
      f.id === s.eksisterende_sak_id ||
      (s.nr && f.nr && norm(f.nr) === norm(s.nr)) ||
      norm(f.tittel) === norm(s.tittel ?? ""));
    if (!eks) {
      maksRekke += 1;
      const { data: ny } = await db.from("mote_saker").insert({
        mote_id: mid, nr: s.nr || null, tittel: s.tittel, type: s.type ?? "annet", rekkefolge: maksRekke,
        tekst_md: utdrag, forslag: s.forslag || null, vedtak: s.vedtak || null, utfall: s.utfall || null, sammendrag: s.sammendrag || null,
        status: (finnes ?? []).length && r.rolle !== "protokoll" ? "ny" : "aktiv",
        endringer: (finnes ?? []).length ? [{ dato: idag, hva: `Ny sak i «${dok.filnavn}»`, dokument_id: dok.id }] : [],
      }).select("id").single();
      if (ny && s.videre?.dato) await sendVidere(db, mid, ny.id, s, idag);
      continue;
    }
    const opp: Record<string, unknown> = {};
    const endr = [...(eks.endringer ?? [])];
    if (s.vedtak) opp.vedtak = s.vedtak;
    if (s.utfall) opp.utfall = s.utfall;
    if (s.forslag && !eks.forslag) opp.forslag = s.forslag;
    if (s.sammendrag && !eks.sammendrag) opp.sammendrag = s.sammendrag;
    if (!eks.tekst_md && utdrag) opp.tekst_md = utdrag;
    if (["tillegg", "endret", "trukket"].includes(s.endring) && r.rolle !== "protokoll") {
      if (utdrag && eks.tekst_md && !eks.tekst_md.includes(utdrag.slice(0, 200))) {
        opp.tekst_md = `${eks.tekst_md}\n\n---\n\n### ${s.endring === "endret" ? "Endret" : "Tillegg"} ${idag} – ${dok.filnavn}\n\n${utdrag}`;
      }
      if (s.endring === "endret" && s.forslag && s.forslag !== eks.forslag) opp.forslag = s.forslag;
      opp.status = s.endring === "trukket" ? "trukket" : "endret";
      opp.lest = false;
      endr.push({ dato: idag, hva: s.endring_tekst || `${s.endring} i «${dok.filnavn}»`, dokument_id: dok.id });
      opp.endringer = endr;
    }
    if (Object.keys(opp).length) await db.from("mote_saker").update(opp).eq("id", eks.id);
    if (s.videre?.dato) await sendVidere(db, mid, eks.id, s, idag);
  }

  // 3. Dokumentet
  const sakId = saker.length === 1 && r.rolle !== "protokoll"
    ? (await db.from("mote_saker").select("id").eq("mote_id", mid).eq("tittel", saker[0].tittel).maybeSingle()).data?.id ?? null
    : null;
  await db.from("mote_dokumenter").update({
    mote_id: mid, sak_id: sakId, rolle: dok.rolle !== "sakspapir" && dok.rolle !== "annet" ? dok.rolle : r.rolle,
    sammendrag: r.dokument_sammendrag || null, status: "ferdig", feil: null,
  }).eq("id", dok.id);
}

// ---------- Utsatte saker: legg saken inn i møtet den er sendt videre til (Tor 3.12.2026) ----------
// deno-lint-ignore no-explicit-any
async function sendVidere(db: SupabaseClient, fraMote: string, fraSak: string, s: any, idag: string) {
  if (!/^\d{4}-\d{2}-\d{2}/.test(s.videre.dato)) return;
  const { data: kilde } = await db.from("mote_moter").select("organ,tittel").eq("id", fraMote).single();
  const organ = s.videre.organ || kilde?.organ || "";
  const dag = new Date(`${s.videre.dato.slice(0, 10)}T12:00:00+01:00`);
  const fra = new Date(dag.getTime() - 3 * 864e5).toISOString(), til = new Date(dag.getTime() + 3 * 864e5).toISOString();
  let { data: m } = await db.from("mote_moter").select("id").eq("organ", organ).neq("id", fraMote).gte("start", fra).lte("start", til).limit(1).maybeSingle();
  if (!m) {
    const tittel = s.videre.tittel || `${organ.split(",")[0]} ${dag.toLocaleDateString("nb-NO", { day: "numeric", month: "long", year: "numeric", timeZone: "Europe/Oslo" })}`;
    m = (await db.from("mote_moter").insert({ tittel, organ, start: `${s.videre.dato.slice(0, 10)}T09:00:00+01:00`, status: "kommende" }).select("id").single()).data;
  }
  if (!m) return;
  const { data: har } = await db.from("mote_saker").select("id,fra_sak").eq("mote_id", m.id);
  const lik = (har ?? []).find((x) => x.fra_sak === fraSak);
  if (lik) return;
  const { data: alle } = await db.from("mote_saker").select("id,nr,tittel,fra_sak,rekkefolge").eq("mote_id", m.id);
  const samme = (alle ?? []).find((x) => !x.fra_sak && ((s.nr && x.nr && norm(x.nr) === norm(s.nr)) || norm(x.tittel) === norm(s.tittel ?? "")));
  if (samme) { await db.from("mote_saker").update({ fra_sak: fraSak }).eq("id", samme.id); return; }
  await db.from("mote_saker").insert({
    mote_id: m.id, nr: s.nr || null, tittel: s.tittel, type: s.type ?? "vedtak",
    rekkefolge: Math.max(0, ...(alle ?? []).map((x) => x.rekkefolge ?? 0)) + 1, tekst_md: "",
    sammendrag: `Utsatt fra ${kilde?.tittel ?? "et tidligere møte"}.${s.utfall ? " " + s.utfall : ""}`,
    status: "ny", fra_sak: fraSak, endringer: [{ dato: idag, hva: `Utsatt fra ${kilde?.tittel ?? "et tidligere møte"}` }],
  });
}

// ---------- Oppsummering av et møte ----------
const OPPSUM_VERKTOY = {
  name: "oppsummering",
  description: "Sammendrag av møtet og hver sak.",
  input_schema: {
    type: "object",
    properties: {
      mote_sammendrag: { type: "string", description: "2–4 setninger: hva møtet handlet om og de viktigste vedtakene/sakene å ta stilling til" },
      saker: {
        type: "array",
        items: {
          type: "object",
          properties: {
            id: { type: "string" },
            sammendrag: { type: "string", description: "1–3 korte setninger: hva saken gjelder og hva som ble/skal vedtas" },
            type: { type: "string", enum: ["vedtak", "orientering", "diskusjon", "valg", "eventuelt", "annet"] },
          },
          required: ["id", "sammendrag"],
        },
      },
    },
    required: ["mote_sammendrag", "saker"],
  },
};

async function oppsummer(db: SupabaseClient, moteId: string) {
  const { data: m } = await db.from("mote_moter").select("*").eq("id", moteId).single();
  const { data: ss } = await db.from("mote_saker").select("id,nr,tittel,type,forslag,vedtak,tekst_md,sammendrag").eq("mote_id", moteId).order("rekkefolge");
  if (!m || !ss?.length) return;
  const melding = `Møte: ${m.tittel} (${m.organ}) ${m.start ?? ""} – status ${m.status}\n\n` + ss.map((s) =>
    `SAK id=${s.id}: ${s.nr ?? ""} ${s.tittel}\nForslag: ${s.forslag ?? "–"}\nVedtak: ${s.vedtak ?? "–"}\n${(s.tekst_md ?? "").slice(0, 4000)}`).join("\n\n---\n\n");
  const r = await claude(`Du er sekretæren til Tor Sparhell. Lag korte, presise sammendrag på norsk av møtet og hver sak, for mobilskjerm. Svar bare med verktøyet «oppsummering».
Skriv i fortid når møtet er avholdt (hva ble vedtatt), ellers hva Tor skal ta stilling til. Ikke gjenta tittelen. Ikke finn på noe.
Sett type: vedtak (det fattes/ble fattet et realt vedtak), orientering, diskusjon, valg, eventuelt eller annet.`, melding, OPPSUM_VERKTOY, 8000);
  await db.from("mote_moter").update({ sammendrag: r.mote_sammendrag }).eq("id", moteId);
  for (const s of r.saker ?? []) {
    const opp: Record<string, unknown> = { sammendrag: s.sammendrag };
    if (s.type) opp.type = s.type;
    await db.from("mote_saker").update(opp).eq("id", s.id).eq("mote_id", moteId);
  }
}

// ---------- Spørsmål til KI ----------
const SPOR_SYSTEM = `Du er sekretæren og rådgiveren til Tor Sparhell (kasserer i Lokomotivpersonalets Forening Oslo, styret og FU, LO-regionrådene, SV).
Du hjelper ham å forberede seg til møter: lese lange sakspapirer, se hva som er nytt, finne ut hva som er vedtatt før, og komme fram til et standpunkt.
Svar på norsk, kort og konkret, tilpasset mobilskjerm (korte avsnitt, punktlister ved behov). Bygg på grunnlaget under.
Vis til sak og møte med nummer og dato når du bruker historikken (f.eks. «FU 12.11.2026, sak 89/26»). Står det ikke i grunnlaget, si det – ikke gjett.
Når Tor ber om hjelp til å ta stilling: gi de viktigste argumentene for og mot, hva det koster, om det henger sammen med tidligere vedtak,
hva han bør spørre om i møtet, og et forslag til standpunkt han kan være uenig i. Beslutningen er hans.`;

const STOPP = new Set("og i på av for til med som det den de er var har en et om at ikke kan skal vi hva hvordan hvem når hvor sist vedtok vedtak sak saker møte møtet møter oss jeg du han hun dette disse fra eller men så også vil".split(" "));

async function spor(db: SupabaseClient, sporsmal: string, moteId?: string, sakId?: string) {
  const deler: string[] = [];
  let mid = moteId;
  if (sakId) {
    const { data: s } = await db.from("mote_saker").select("*").eq("id", sakId).single();
    if (s) {
      mid = s.mote_id;
      deler.push(`SAKEN TOR SER PÅ: ${s.nr ?? ""} ${s.tittel}\nType: ${s.type}\nForslag til vedtak: ${s.forslag ?? "–"}\nVedtak: ${s.vedtak ?? "–"}\n` +
        `Tors standpunkt: ${s.mitt_standpunkt ?? "ikke valgt"}\nTors notater: ${s.mine_notater || "–"}\nEndringer: ${JSON.stringify(s.endringer)}\n\nSaksframstilling:\n${(s.tekst_md ?? "").slice(0, 40000)}`);
      const { data: dk } = await db.from("mote_dokumenter").select("filnavn,tekst_md").eq("sak_id", sakId).limit(5);
      for (const d of dk ?? []) deler.push(`VEDLEGG «${d.filnavn}»:\n${(d.tekst_md ?? "").slice(0, 15000)}`);
    }
  }
  if (mid) {
    const { data: m } = await db.from("mote_moter").select("*").eq("id", mid).single();
    const { data: ss } = await db.from("mote_saker").select("nr,tittel,type,forslag,vedtak,sammendrag,tekst_md,mitt_standpunkt,mine_notater,status").eq("mote_id", mid).order("rekkefolge");
    if (m) {
      deler.push(`MØTET: ${m.tittel} (${m.organ}) ${m.start ?? ""} ${m.sted ?? ""}\nTors notater til møtet: ${m.mine_notater || "–"}\n` +
        (ss ?? []).map((s) => `- ${s.nr ?? ""} ${s.tittel} [${s.type}${s.status !== "aktiv" ? ", " + s.status : ""}] ` +
          `Forslag: ${s.forslag ?? "–"} | Vedtak: ${s.vedtak ?? "–"} | Tors standpunkt: ${s.mitt_standpunkt ?? "–"} | Notat: ${s.mine_notater || "–"}\n  ` +
          (sakId ? (s.sammendrag ?? "") : (s.tekst_md ?? "").slice(0, 3000))).join("\n"));
    }
  }
  // Historikk: fulltekstsøk på ordene i spørsmålet (+ sakstittelen)
  const ord = (sporsmal + " " + (deler[0]?.split("\n")[0] ?? "")).toLowerCase().match(/[\p{L}\p{N}]{4,}/gu) ?? [];
  const sok = [...new Set(ord.filter((o) => !STOPP.has(o)))].slice(0, 12);
  if (sok.length) {
    const { data: treff } = await db.from("mote_saker")
      .select("nr,tittel,vedtak,forslag,sammendrag,tekst_md,mote_id,mote_moter(tittel,organ,start)")
      .textSearch("sok", sok.map((o) => `${o}:*`).join(" | "), { config: "norwegian" })
      .neq("mote_id", mid ?? "00000000-0000-0000-0000-000000000000")
      .limit(25);
    // deno-lint-ignore no-explicit-any
    const t = (treff ?? []) as any[];
    t.sort((a, b) => String(b.mote_moter?.start ?? "").localeCompare(String(a.mote_moter?.start ?? "")));
    if (t.length) deler.push("TIDLIGERE SAKER SOM KAN VÆRE RELEVANTE (nyeste først):\n" + t.map((s) =>
      `- ${s.mote_moter?.tittel} (${s.mote_moter?.organ}) ${String(s.mote_moter?.start ?? "").slice(0, 10)}, sak ${s.nr ?? ""} ${s.tittel}\n  ` +
      `Forslag: ${s.forslag ?? "–"}\n  Vedtak: ${s.vedtak ?? "–"}\n  ${(s.sammendrag || (s.tekst_md ?? "").slice(0, 600)).replace(/\n+/g, " ")}`).join("\n"));
  }
  // Møteoversikt siste år
  const { data: alle } = await db.from("mote_moter").select("tittel,organ,start,status").gte("start", new Date(Date.now() - 400 * 864e5).toISOString()).order("start");
  deler.push("ALLE MØTER SISTE ÅR OG FRAMOVER:\n" + (alle ?? []).map((m) => `- ${String(m.start ?? "").slice(0, 10)} ${m.tittel} (${m.organ}) ${m.status}`).join("\n"));
  deler.push(`I dag er ${new Date().toISOString().slice(0, 10)}.`);

  const tekst = await claude(SPOR_SYSTEM, `${deler.join("\n\n=====\n\n")}\n\n=====\n\nTORS SPØRSMÅL: ${sporsmal}`, undefined, 3000);
  const { data: lagret } = await db.from("mote_samtaler").insert({ mote_id: mid ?? null, sak_id: sakId ?? null, sporsmal, svar: tekst }).select("*").single();
  return lagret ?? { sporsmal, svar: tekst };
}


// ---------- «Claude følger med» (vakt) ----------
const VAKT_FINN = `Du lytter på et møte i fagforening/politikk for Tor. Du får det som nettopp ble sagt (automatisk transkripsjon, kan ha feilhørte ord).
Plukk ut påstander som kan sjekkes mot tidligere møter og dokumenter: tall og beløp, datoer, vedtak («vi har vedtatt», «det har vi aldri»), hvem som har gjort hva, og hva organisasjonen har ment før. Ikke meninger, høflighet eller prat.
For hver påstand: gi 3–6 søkeord på norsk bokmål i grunnform, med både sammensatte ord og delene (f.eks. «vedlikeholdsetterslep», «etterslep», «vedlikehold»).
Høyst 4 påstander. Ingen påstander er et helt vanlig svar. Bruk verktøyet «pastander».`;
const VAKT_FINN_V = { name: "pastander", description: "Påstander som kan sjekkes", input_schema: { type: "object", properties: {
  pastander: { type: "array", items: { type: "object", properties: {
    pastand: { type: "string", description: "Påstanden, kort og presist, med tall" },
    hvem: { type: "string", description: "Hvem som sa det, hvis det går fram" },
    sokeord: { type: "array", items: { type: "string" } } }, required: ["pastand", "sokeord"] } } }, required: ["pastander"] } };
const VAKT_SJEKK = `Du hjelper Tor å oppdage feil i det som sies i et møte. Du får påstander fra møtet og utdrag fra Tors eget arkiv (tidligere møter, vedtak, hans egne notater markert TORS NOTAT, dokumenter og referater).
Vurder hver påstand bare mot utdragene. «motsier» bare når et utdrag sier noe annet om nøyaktig det samme (annet tall, annen dato, motsatt vedtak). Ulike år, ulike definisjoner eller ulik avgrensning: si det i forklaringen. «stemmer» når et utdrag bekrefter den. Ellers «ukjent».
Skriv kort på norsk bokmål. Bruk verktøyet «vurdering».`;
const VAKT_SJEKK_V = { name: "vurdering", description: "Vurdering av hver påstand", input_schema: { type: "object", properties: {
  vurderinger: { type: "array", items: { type: "object", properties: {
    nr: { type: "integer" }, status: { type: "string", enum: ["motsier", "stemmer", "ukjent"] },
    forklaring: { type: "string" }, kilde_nr: { type: "integer", description: "Nummeret på utdraget det bygger på" },
    lapp: { type: "string", description: "Én til to setninger Tor ser i referatet, f.eks. «Ronny: 130 mrd. Ditt notat fra FU 12. nov: 200 mrd. Kan være ulike år.»" } },
    required: ["nr", "status"] } } }, required: ["vurderinger"] } };

async function vakt(db: SupabaseClient, inn: { tekst: string; mote_id?: string; sak?: string; sonnet?: boolean }) {
  forbruk = { usd: 0, inn: 0, ut: 0 };
  const funnet = await claude(VAKT_FINN, (inn.sak ? `Saken nå: ${inn.sak}\n\n` : "") + `Nettopp sagt:\n${inn.tekst}`,
    VAKT_FINN_V, 1500, "claude-haiku-5-5");
  const pastander = (funnet.pastander ?? []).slice(0, 4);
  if (!pastander.length) return { lapper: [], pastander: [], usd: forbruk.usd };
  // Søk i arkivet for hver påstand
  const utdrag: { nr: number; kilde: string; tittel: string; dato: string; tekst: string }[] = [];
  for (const p of pastander) {
    const { data } = await db.rpc("mote_arkiv_sok", { ord: p.sokeord, unntatt: inn.mote_id ?? null, n: 5 });
    for (const d of data ?? []) {
      if (utdrag.some((u) => u.tittel === d.tittel && u.tekst === d.tekst)) continue;
      utdrag.push({ nr: utdrag.length + 1, kilde: d.kilde, tittel: d.tittel, dato: String(d.dato ?? "").slice(0, 10), tekst: d.tekst });
    }
  }
  if (!utdrag.length) return { lapper: [], pastander, usd: forbruk.usd };
  const melding = "PÅSTANDER FRA MØTET:\n" + pastander.map((p: any, i: number) => `${i + 1}. ${p.pastand}${p.hvem ? ` (${p.hvem})` : ""}`).join("\n") +
    "\n\nUTDRAG FRA TORS ARKIV:\n" + utdrag.map((u) => `[${u.nr}] ${u.kilde} · ${u.tittel} · ${u.dato}\n${u.tekst}`).join("\n\n");
  const v = await claude(VAKT_SJEKK, melding, VAKT_SJEKK_V, 2000, "claude-haiku-5-5");
  let kandidater = (v.vurderinger ?? []).filter((x: any) => x.status === "motsier");
  // Sonnet sjekker funnene før Tor ser dem (færre falske alarmer)
  if (kandidater.length && inn.sonnet !== false) {
    const s = await claude(VAKT_SJEKK + "\nDu er andre kontroll: vær streng, og vurder bare påstandene Haiku mente var motsagt.",
      melding + "\n\nHAIKU MENTE DISSE ER MOTSAGT: " + kandidater.map((k: any) => k.nr).join(", "), VAKT_SJEKK_V, 2000, "claude-sonnet-5-5");
    kandidater = (s.vurderinger ?? []).filter((x: any) => x.status === "motsier");
  }
  const lapper = kandidater.map((k: any) => {
    const u = utdrag.find((x) => x.nr === k.kilde_nr);
    return { pastand: pastander[k.nr - 1]?.pastand, lapp: k.lapp ?? k.forklaring, forklaring: k.forklaring,
      kilde: u ? { type: u.kilde, tittel: u.tittel, dato: u.dato, utdrag: u.tekst } : null };
  });
  return { lapper, pastander, vurderinger: v.vurderinger, utdrag: utdrag.length, usd: Number(forbruk.usd.toFixed(5)) };
}

// ---------- Inngang ----------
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

    const handling = new URL(req.url).pathname.split("/").filter(Boolean).pop();
    const inn = await req.json().catch(() => ({}));

    if (handling === "last-opp") {
      const bytes = inn.base64 ? Uint8Array.from(atob(inn.base64), (c) => c.charCodeAt(0)) : null;
      let sti: string | null = null;
      if (bytes) {
        // Storage tåler bare ASCII i nøkkelen
        const trygt = String(inn.filnavn ?? "dokument").replace(/[æÆ]/g, "ae").replace(/[øØ]/g, "o").replace(/[åÅ]/g, "a")
          .normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^A-Za-z0-9._ -]/g, "_").slice(-120);
        sti = `${new Date().getFullYear()}/${crypto.randomUUID()}/${trygt}`;
        const { error } = await db.storage.from("mote").upload(sti, bytes, { contentType: inn.mime ?? "application/octet-stream" });
        if (error) throw error;
      }
      const { data: dok, error } = await db.from("mote_dokumenter").insert({
        mote_id: inn.mote_id ?? null, sak_id: inn.sak_id ?? null, filnavn: inn.filnavn ?? "dokument", mime: inn.mime ?? null,
        sti, storrelse: bytes?.length ?? null, rolle: inn.rolle ?? "sakspapir", kilde: inn.kilde ?? null,
        avsender: inn.avsender ?? null, kontekst: inn.kontekst ?? null, mottatt: inn.mottatt ?? new Date().toISOString(), tekst_md: inn.tekst_md ?? null,
        status: inn.tolk === false ? "ferdig" : "ny",
      }).select("*").single();
      if (error) throw error;
      if (inn.tolk !== false && inn.api) {
        // Bare når noen ber om det: tolk med API-nøkkelen (koster credits)
        if (inn.vent) await tolk(db, dok.id, inn.mote_id);
        else iBakgrunnen(tolk(db, dok.id, inn.mote_id).catch((e) => console.error("tolk", e)));
      } else if (bytes && !inn.tekst_md) {
        const t = await tekstFraFil(bytes, inn.mime ?? "", inn.filnavn ?? "");
        await db.from("mote_dokumenter").update({ tekst_md: t }).eq("id", dok.id);
      }
      return svar(200, { dokument_id: dok.id, sti });
    }
    if (handling === "tolk" && !inn.api) {
      // Standard: legg i kø. Claude-kjøringene (abonnementet) leser køen og kaller /forinn.
      const { data: d } = await db.from("mote_dokumenter").select("id,tekst_md,sti,mime,filnavn").eq("id", inn.dokument_id).single();
      if (d && !d.tekst_md && d.sti) {
        const { data: fil } = await db.storage.from("mote").download(d.sti);
        if (fil) await db.from("mote_dokumenter").update({ tekst_md: await tekstFraFil(new Uint8Array(await fil.arrayBuffer()), d.mime ?? "", d.filnavn) }).eq("id", d.id);
      }
      await db.from("mote_dokumenter").update({ status: "ny", feil: null, mote_id: inn.mote_id ?? undefined }).eq("id", inn.dokument_id);
      return svar(202, { ok: true, ko: true });
    }
    if (handling === "forinn") {
      // { dokument_id, resultat } – resultatet fra en Claude-kjøring (samme form som verktøyet «dokument»)
      const { data: dok } = await db.from("mote_dokumenter").select("*").eq("id", inn.dokument_id).single();
      if (!dok) return svar(404, { feil: "Fant ikke dokumentet" });
      try {
        await forInn(db, dok, dok.tekst_md ?? "", inn.resultat, inn.mote_id);
      } catch (e) {
        await db.from("mote_dokumenter").update({ status: "feilet", feil: "forinn: " + String((e as Error).message ?? e) }).eq("id", dok.id);
        throw e;
      }
      return svar(200, { ok: true });
    }
    if (handling === "tolk") {
      if (inn.vent) { await tolk(db, inn.dokument_id, inn.mote_id); return svar(200, { ok: true }); }
      iBakgrunnen(tolk(db, inn.dokument_id, inn.mote_id).catch((e) => console.error("tolk", e)));
      return svar(202, { ok: true });
    }
    if (handling === "oppsummer") {
      // { mote_id } eller { alle: true } (alle møter uten sammendrag, ett om gangen i bakgrunnen)
      const jobb = async () => {
        let ids: string[] = inn.mote_id ? [inn.mote_id] : [];
        if (inn.alle) {
          const { data } = await db.from("mote_moter").select("id").is("sammendrag", null).order("start", { ascending: false }).limit(60);
          ids = (data ?? []).map((d) => d.id);
        }
        const feil: string[] = [];
        for (const id of ids) {
          try { await oppsummer(db, id); } catch (e) { console.error("oppsummer", id, e); feil.push(String((e as Error).message ?? e)); }
        }
        return feil;
      };
      if (inn.vent) { const feil = await jobb(); return svar(feil.length ? 500 : 200, { ok: !feil.length, feil }); }
      iBakgrunnen(jobb());
      return svar(202, { ok: true });
    }
    if (handling === "spor") {
      if (!inn.sporsmal) return svar(400, { feil: "Mangler spørsmål" });
      return svar(200, await spor(db, inn.sporsmal, inn.mote_id, inn.sak_id));
    }
    if (handling === "vakt") {
      if (!inn.tekst) return svar(400, { feil: "Mangler tekst" });
      return svar(200, await vakt(db, inn));
    }
    return svar(404, { feil: "Ukjent handling" });
  } catch (e) {
    console.error(e);
    return svar(500, { feil: String((e as Error).message ?? e) });
  }
});
