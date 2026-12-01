// Edge-funksjonen «brev-regelforslag» i Supabase-prosjektet gjoreliste (verify_jwt = true).
// Kopi av det som er deployet. Endrer du den her, deploy på nytt med deploy_edge_function.
//
// Brev kaller denne når Tor trykker «Lag regel» på en e-post. Claude ser på e-posten og
// lignende e-poster fra samme avsender/domene, forstår hvorfor Tor vil filtrere den (som regel:
// støy, reklame, varsler han ikke trenger) og foreslår et presist mønster som tar støyen uten å
// ta viktig e-post (kvitteringer, fakturaer, ordre, sikkerhet) fra samme avsender.
// Svaret er strukturert (verktøyet «forslag»), så appen kan fylle ut regelen direkte.
// Claude ser også Tors eksisterende regler. Er e-posten samme slags støy som en av dem
// (for eksempel «bygg feilet» fra GitHub for en annen app), foreslås det å utvide den regelen
// (utvid_regel_id) i stedet for å lage en ny (Tor 1.12.2026).
// Nøkkelen ligger i hemmeligheten ANTHROPIC_API_KEY (samme som Vaner). Aldri i appen.
// Bare Tor (is_owner()) kan bruke den.
import { createClient } from "npm:@supabase/supabase-js@2";

const MODELL = "claude-haiku-5-5";   // rask; forslaget skal komme mens arket åpnes

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
};
const svar = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const SYSTEM = `Du hjelper Tor med å lage e-postfiltre (regler) i e-postappen hans Brev, som Gmails filtre.
Tor har åpnet én e-post og trykket «Lag regel». Nesten alltid betyr det at han vil bli kvitt støy:
reklame, nyhetsbrev, kundeklubb, automatiske varsler (for eksempel «sertifikat trukket tilbake» fra Apple),
uten å miste viktig e-post fra samme avsender (kvitteringer, ordrebekreftelser, fakturaer, frakt,
sikkerhetsvarsler, personlige svar).

Oppgaven din: finn det mest presise mønsteret som fanger denne typen e-post og ikke den viktige.
- Se på de lignende e-postene fra samme avsender eller domene. Bruk dem til å teste mønsteret i hodet:
  hvilke ville blitt fanget, og er noen av dem viktige?
- Foretrekk avsenderadresse (eller domene) kombinert med et ord i emnet som skiller støyen fra det viktige,
  når avsenderen også sender viktig e-post. Er avsenderen bare støy, holder avsenderen alene.
- Bruk «inneholder ikke» når det trengs for å slippe gjennom viktige (for eksempel emne inneholder ikke «kvittering»).
- Velg handlinger som Gmail ville: støy → archive + markRead + silence. Søppel → trash. Fest bare det viktige.
- Ikke foreslå videresending med mindre e-posten tydelig handler om det.
- Velg en mappe (move) bare hvis den finnes i listen over mapper.

Feltene: from (avsendernavn og adresse), to (mottakere), subject (emne), anywhere (avsender, emne,
mottakere og starten av teksten). Operatorer: contains, notContains, equals, startsWith, endsWith.
Verdiene sammenlignes uten forskjell på store og små bokstaver.

Tors eksisterende regler står nederst i meldingen, med noen eksempler på e-post hver av dem fanger.
Se alltid på dem først:
- Hvis e-posten er samme slags som det en regel allerede fanger (samme hensikt: samme type varsel
  eller støy fra samme tjeneste, bare for en annen app, et annet prosjekt eller en annen variant),
  skal du UTVIDE den regelen i stedet for å lage en ny: sett utvid_regel_id til regelens id.
  Da er betingelser og match det NYE, komplette settet for den regelen. Det må fortsatt fange alt
  regelen fanget før (se eksemplene) og i tillegg den nye e-posten. Betingelsene er flate (alle må
  stemme, eller minst én må stemme), så utvid ved å gjøre mønsteret mer generelt (for eksempel ta bort
  appnavnet og bruke det felles ordet i emnet), ikke ved å blande «og» og «eller».
  Behold regelens handlinger og mappe. navn kan justeres så det dekker begge (for eksempel
  «GitHub: bygg som feilet»). forklaring: si kort at du utvider regelen og hvorfor.
- Hvis e-posten handler om noe annet enn alle reglene, lag en ny regel og la utvid_regel_id stå tom.
- Utvid bare når det er logisk. Er du i tvil, lag en ny regel.

Svar alltid med verktøyet «forslag». forklaring: én kort setning på norsk (maks ca. 20 ord) til Tor om
hvorfor mønsteret er valgt, gjerne hva som slipper gjennom. navn: et kort navn på regelen.`;

const VERKTOY = {
  name: "forslag",
  description: "Forslaget til regel.",
  input_schema: {
    type: "object",
    properties: {
      navn: { type: "string" },
      forklaring: { type: "string" },
      match: { type: "string", enum: ["all", "any"] },
      betingelser: {
        type: "array",
        items: {
          type: "object",
          properties: {
            felt: { type: "string", enum: ["from", "to", "subject", "anywhere"] },
            op: { type: "string", enum: ["contains", "notContains", "equals", "startsWith", "endsWith"] },
            verdi: { type: "string" },
          },
          required: ["felt", "op", "verdi"],
        },
      },
      handlinger: {
        type: "array",
        items: { type: "string", enum: ["archive", "markRead", "silence", "trash", "flag", "move", "forward"] },
      },
      mappe: { type: "string" },
      har_vedlegg: { type: "boolean" },
      treffer_av_lignende: { type: "integer", description: "Hvor mange av de lignende e-postene mønsteret fanger" },
      utvid_regel_id: { type: "string", description: "id til en eksisterende regel som skal utvides. Tom = ny regel." },
    },
    required: ["navn", "forklaring", "match", "betingelser", "handlinger"],
  },
};

type Lignende = { fra: string; emne: string; dato?: string };
type Betingelse = { felt: string; op: string; verdi: string };
type Regel = { id: string; navn: string; match: string; betingelser: Betingelse[]; handlinger: string[]; mappe?: string; eksempler?: string[] };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const auth = req.headers.get("Authorization") ?? "";
    const bruker = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: auth } }, auth: { persistSession: false },
    });
    const { data: eier } = await bruker.rpc("is_owner");
    if (eier !== true) return svar(403, { feil: "Bare for Tor" });

    const nokkel = Deno.env.get("ANTHROPIC_API_KEY");
    if (!nokkel) return svar(503, { feil: "Claude er ikke satt opp" });

    const inn = await req.json();
    const lignende: Lignende[] = (inn.lignende ?? []).slice(0, 40);
    const tekst = String(inn.tekst ?? "").slice(0, 2500);
    const regler: Regel[] = (inn.regler ?? []).slice(0, 80);
    const melding = `E-posten Tor har åpnet:
Fra: ${inn.fra_navn ?? ""} <${inn.fra_adresse ?? ""}>
Til: ${(inn.til ?? []).join(", ")}
Emne: ${inn.emne ?? ""}
Har vedlegg: ${inn.har_vedlegg ? "ja" : "nei"}
Starten av teksten:
${tekst}

Lignende e-poster fra samme avsender eller domene (${lignende.length}):
${lignende.map((l) => `- ${l.dato ?? ""} | ${l.fra} | ${l.emne}`).join("\n") || "(ingen)"}

Mapper som finnes: ${(inn.mapper ?? []).slice(0, 60).join(", ") || "(ukjent)"}

Tors eksisterende regler (${regler.length}):
${regler.map((g) => `- id ${g.id} | «${g.navn}» | ${g.match === "any" ? "minst én" : "alle"}: ` +
      (g.betingelser ?? []).map((b) => `${b.felt} ${b.op} «${b.verdi}»`).join("; ") +
      ` | handlinger: ${(g.handlinger ?? []).join(", ")}${g.mappe ? ` (mappe ${g.mappe})` : ""}` +
      ((g.eksempler ?? []).length ? `\n    fanger f.eks.: ${(g.eksempler ?? []).slice(0, 5).join(" / ")}` : "")).join("\n") || "(ingen)"}`;

    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "x-api-key": nokkel, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({
        model: MODELL,
        max_tokens: 900,
        system: SYSTEM,
        tools: [VERKTOY],
        tool_choice: { type: "tool", name: "forslag" },
        messages: [{ role: "user", content: melding }],
      }),
    });
    if (!r.ok) return svar(502, { feil: `Claude svarte ${r.status}`, detalj: (await r.text()).slice(0, 300) });
    const j = await r.json();
    const bruk = (j.content ?? []).find((c: { type: string }) => c.type === "tool_use");
    if (!bruk) return svar(502, { feil: "Claude ga ikke noe forslag" });
    return svar(200, bruk.input);
  } catch (e) {
    return svar(500, { feil: String((e as Error)?.message ?? e).slice(0, 300) });
  }
});
