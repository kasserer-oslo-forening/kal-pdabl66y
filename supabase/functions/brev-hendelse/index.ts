// Brev: finner møtet/hendelsen i en e-post MED vedlegg (Tor 3.12.2026).
// Uten vedlegg gjør telefonen/Macen det selv (Apples språkmodell, gratis). Med PDF-er (innkallinger,
// sakslister) står tid og sted ofte bare i vedlegget, og da leser Claude både e-posten og vedlegget,
// og sjekker mot Tors kalender om møtet alt står der (også når navnet er forkortet, f.eks. «FSmøte»).
// Nøkkelen ligger i hemmeligheten ANTHROPIC_API_KEY. Bare Tor (is_owner()) kan bruke den.
import { createClient } from "npm:@supabase/supabase-js@2";

const MODELL = "claude-haiku-5-5";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
};
const svar = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const SYSTEM = `Du leser en e-post til Tor, med vedleggene, og finner ut om den innkaller til, inviterer til eller
avtaler et konkret møte, en avtale eller et arrangement på en bestemt dag (også styremøter, fylkesstyremøter,
konferanser, kurs og samlinger).
- Les vedleggene nøye: innkallinger og sakslister har ofte dato, klokkeslett og sted bare i vedlegget.
  Klokkeslettet i vedlegget går foran et gjetning. Står det ikke noe klokkeslett noe sted, la time stå tom.
  Gjett ALDRI et klokkeslett.
- found = false for reklame, kvitteringer, fakturaer, forfallsdatoer, frister alene og ting som allerede har vært.
- Regn ut datoen ut fra når e-posten ble sendt.
- Tors kalender for de neste månedene står nederst. Sjekk om møtet alt står der: samme dag og samme
  møte, også når navnet er kortet ned eller skrevet annerledes (for eksempel «SV FSmøte» = «Fylkesstyremøte»
  i Akershus SV, «AU» = arbeidsutvalg), eller samme dag og omtrent samme tid. Sett da finnes_i_kalender = true
  og kalender_tittel til tittelen slik den står i kalenderen.
Svar alltid med verktøyet «hendelse».`;

const VERKTOY = {
  name: "hendelse",
  description: "Møtet/hendelsen i e-posten",
  input_schema: {
    type: "object",
    properties: {
      found: { type: "boolean" },
      title: { type: "string", description: "Kort tittel til kalenderen på norsk" },
      date: { type: "string", description: "yyyy-MM-dd" },
      time: { type: "string", description: "HH:mm, eller tom hvis hele dagen / ikke nevnt" },
      duration_minutes: { type: "integer", description: "Varighet i minutter, 60 hvis ukjent" },
      location: { type: "string" },
      finnes_i_kalender: { type: "boolean" },
      kalender_tittel: { type: "string", description: "Tittelen i kalenderen hvis den finnes, ellers tom" },
    },
    required: ["found", "title", "date", "time", "duration_minutes", "location", "finnes_i_kalender", "kalender_tittel"],
  },
};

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
    const kalender: string[] = (inn.kalender ?? []).slice(0, 400);
    const melding = `Sendt: ${inn.sendt ?? ""}
Fra: ${inn.fra ?? ""}
Emne: ${inn.emne ?? ""}

E-posten:
${String(inn.tekst ?? "").slice(0, 4000)}

Vedleggene (tekst):
${String(inn.vedlegg ?? "").slice(0, 12000)}

Tors kalender (dato tid tittel):
${kalender.join("\n") || "(tom)"}`;

    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "x-api-key": nokkel, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({
        model: MODELL,
        max_tokens: 400,
        system: SYSTEM,
        tools: [VERKTOY],
        tool_choice: { type: "tool", name: "hendelse" },
        messages: [{ role: "user", content: melding }],
      }),
    });
    if (!r.ok) return svar(502, { feil: `Claude svarte ${r.status}`, detalj: (await r.text()).slice(0, 300) });
    const j = await r.json();
    const bruk = (j.content ?? []).find((c: { type: string }) => c.type === "tool_use");
    if (!bruk) return svar(502, { feil: "Claude fant ikke noe svar" });
    return svar(200, bruk.input);
  } catch (e) {
    return svar(500, { feil: String((e as Error)?.message ?? e).slice(0, 300) });
  }
});
