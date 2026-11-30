// Edge-funksjonen «vaner-konto» i Supabase-prosjektet gjoreliste (verify_jwt = false).
// Kopi av det som er deployet. Endrer du den her, deploy på nytt med deploy_edge_function.
//
// Vaner: lager en konto med e-post og passord (e-posten bekreftes automatisk, Supabase sender ingen e-post).
// Glemt passord: Elisabeth ber Tor/Claude, som setter et midlertidig passord med user_metadata.bytt_passord = true.
// Ny konto krever invitasjonskoden fra Tor (sha256 i vaner_oppsett.invitasjonskode_sha256, Tor 01.12.2026).
import { createClient } from "npm:@supabase/supabase-js@2";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const MAKS_KONTOER = 10;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
};
function svar(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return svar(405, { feil: "Bare POST" });
  let inn: Record<string, string>;
  try { inn = await req.json(); } catch { return svar(400, { feil: "Ugyldig forespørsel" }); }
  try {
    if (inn.handling !== "opprett") return svar(400, { feil: "Ukjent handling" });
    const epost = (inn.epost ?? "").trim().toLowerCase();
    const passord = inn.passord ?? "";
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(epost)) return svar(400, { feil: "Skriv inn en gyldig e-postadresse." });
    if (passord.length < 8) return svar(400, { feil: "Passordet må ha minst 8 tegn." });
    const kode = (inn.kode ?? "").trim().toUpperCase();
    const { data: kr } = await admin.from("vaner_oppsett").select("verdi").eq("nokkel", "invitasjonskode_sha256").maybeSingle();
    const hash = [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(kode)))].map((b) => b.toString(16).padStart(2, "0")).join("");
    if (!kr?.verdi || !kode || hash !== kr.verdi) return svar(403, { feil: "Feil invitasjonskode. Spør Tor om koden." });
    const { count } = await admin.from("vaner_kontoer").select("user_id", { count: "exact", head: true });
    if ((count ?? 0) >= MAKS_KONTOER) return svar(403, { feil: "Det kan ikke lages flere kontoer i Vaner." });
    const { data, error } = await admin.auth.admin.createUser({ email: epost, password: passord, email_confirm: true, app_metadata: { vaner: true } });
    if (error || !data.user) {
      const finnes = (error?.message ?? "").toLowerCase().includes("already");
      return svar(finnes ? 409 : 400, { feil: finnes ? "Det finnes allerede en konto med denne e-postadressen. Logg inn i stedet." : "Kunne ikke lage kontoen." });
    }
    const { error: e2 } = await admin.from("vaner_kontoer").insert({ user_id: data.user.id, epost });
    if (e2) throw e2;
    return svar(200, { ok: true });
  } catch (e) {
    console.error(e);
    return svar(500, { feil: "Noe gikk galt. Prøv igjen." });
  }
});
