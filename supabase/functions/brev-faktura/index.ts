// Edge-funksjonen «brev-faktura» i Supabase-prosjektet gjoreliste (verify_jwt = true).
// Kopi av det som er deployet. Endrer du den her, deploy på nytt med deploy_edge_function.
//
// Brev sender teksten fra en faktura (PDF-en leses på telefonen) når Tor trykker «Betal via Fiken».
// Claude henter ut leverandør, beløp, forfall, KID og kontonummer, så Fiken-skallet kan fylle ut
// skjemaene og Tor kan se over før noe sendes. Nøkkelen ligger i ANTHROPIC_API_KEY. Bare Tor (is_owner()).
import { createClient } from "npm:@supabase/supabase-js@2";

const MODELL = "claude-haiku-5-5";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
};
const svar = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const SYSTEM = `Du leser en faktura som Tor (kasserer i NLF Oslo) har fått på e-post, og henter ut feltene
han trenger for å føre og betale den i Fiken. Svar bare med verktøyet «faktura».
- belop: beløpet som skal betales, i kroner som tall (1 249,50 → 1249.5). Ved kreditnota: negativt.
- forfall: forfallsdato som ÅÅÅÅ-MM-DD.
- kid: KID-nummeret nøyaktig som det står, bare sifre. Tomt hvis det ikke finnes.
- kontonummer: mottakers kontonummer, bare sifre (11 sifre for norske kontoer).
- melding: tekst til mottaker hvis det ikke er KID (for eksempel «Faktura 20417»).
- Finner du ikke et felt, la det stå tomt. Ikke gjett tall.
- er_faktura: false hvis dette ikke er en faktura eller regning som skal betales.
- sikkerhet: «høy» bare når beløp, forfall og KID/kontonummer står tydelig.`;

const VERKTOY = {
  name: "faktura",
  description: "Feltene fra fakturaen.",
  input_schema: {
    type: "object",
    properties: {
      er_faktura: { type: "boolean" },
      leverandor: { type: "string" },
      fakturanummer: { type: "string" },
      belop: { type: "number" },
      valuta: { type: "string" },
      fakturadato: { type: "string" },
      forfall: { type: "string" },
      kid: { type: "string" },
      kontonummer: { type: "string" },
      melding: { type: "string" },
      beskrivelse: { type: "string", description: "Kort: hva fakturaen gjelder (maks 8 ord)" },
      sikkerhet: { type: "string", enum: ["høy", "middels", "lav"] },
    },
    required: ["er_faktura", "leverandor", "belop", "forfall", "sikkerhet"],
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
    const melding = `Fra: ${inn.fra ?? ""}
Emne: ${inn.emne ?? ""}
Filnavn: ${inn.filnavn ?? ""}

Teksten i fakturaen:
${String(inn.tekst ?? "").slice(0, 12000)}`;

    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "x-api-key": nokkel, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({
        model: MODELL,
        max_tokens: 600,
        system: SYSTEM,
        tools: [VERKTOY],
        tool_choice: { type: "tool", name: "faktura" },
        messages: [{ role: "user", content: melding }],
      }),
    });
    if (!r.ok) return svar(502, { feil: `Claude svarte ${r.status}`, detalj: (await r.text()).slice(0, 300) });
    const j = await r.json();
    const bruk = (j.content ?? []).find((c: { type: string }) => c.type === "tool_use");
    if (!bruk) return svar(502, { feil: "Claude fant ikke feltene" });
    return svar(200, bruk.input);
  } catch (e) {
    return svar(500, { feil: String((e as Error)?.message ?? e).slice(0, 300) });
  }
});
