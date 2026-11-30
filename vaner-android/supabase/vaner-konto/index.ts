// Edge-funksjonen «vaner-konto» i Supabase-prosjektet gjoreliste (verify_jwt = false).
// Kopi av det som er deployet. Endrer du den her, deploy på nytt med deploy_edge_function.
//
// Vaner: opprett konto, gjenopprett passord med gjenopprettingskode, og lag ny kode.
// Gjør sin egen autentisering, fordi «opprett» og «gjenopprett» kalles uten innlogging.
import { createClient } from "npm:@supabase/supabase-js@2";

const url = Deno.env.get("SUPABASE_URL")!;
const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const MAKS_KONTOER = 10;
const TEGN = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
};
function svar(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}
function lagKode(): string {
  const b = new Uint8Array(16);
  crypto.getRandomValues(b);
  let s = "";
  for (let i = 0; i < 16; i++) { s += TEGN[b[i] % TEGN.length]; if (i % 4 === 3 && i < 15) s += "-"; }
  return s;
}
function normaliser(k: string) { return k.toUpperCase().replace(/[^A-Z0-9]/g, ""); }
async function hash(k: string) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("vaner:" + normaliser(k)));
  return Array.from(new Uint8Array(d)).map((x) => x.toString(16).padStart(2, "0")).join("");
}
async function lagreNyKode(userId: string, epost: string) {
  const kode = lagKode();
  const { error } = await admin.from("vaner_gjenoppretting").upsert({
    user_id: userId, epost: epost.toLowerCase(), kode_hash: await hash(kode), feil_forsok: 0, sperret_til: null, oppdatert: new Date().toISOString(),
  });
  if (error) throw error;
  return kode;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return svar(405, { feil: "Bare POST" });
  let inn: Record<string, string>;
  try { inn = await req.json(); } catch { return svar(400, { feil: "Ugyldig forespørsel" }); }
  const handling = inn.handling;
  try {
    if (handling === "opprett") {
      const epost = (inn.epost ?? "").trim().toLowerCase();
      const passord = inn.passord ?? "";
      if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(epost)) return svar(400, { feil: "Skriv inn en gyldig e-postadresse." });
      if (passord.length < 8) return svar(400, { feil: "Passordet må ha minst 8 tegn." });
      const { count } = await admin.from("vaner_gjenoppretting").select("user_id", { count: "exact", head: true });
      if ((count ?? 0) >= MAKS_KONTOER) return svar(403, { feil: "Det kan ikke lages flere kontoer i Vaner." });
      const { data, error } = await admin.auth.admin.createUser({ email: epost, password: passord, email_confirm: true, app_metadata: { vaner: true } });
      if (error || !data.user) {
        const finnes = (error?.message ?? "").toLowerCase().includes("already");
        return svar(finnes ? 409 : 400, { feil: finnes ? "Det finnes allerede en konto med denne e-postadressen. Logg inn i stedet." : "Kunne ikke lage kontoen." });
      }
      const kode = await lagreNyKode(data.user.id, epost);
      return svar(200, { kode });
    }

    if (handling === "gjenopprett") {
      const epost = (inn.epost ?? "").trim().toLowerCase();
      const passord = inn.passord ?? "";
      if (passord.length < 8) return svar(400, { feil: "Passordet må ha minst 8 tegn." });
      const { data: rad } = await admin.from("vaner_gjenoppretting").select("*").eq("epost", epost).maybeSingle();
      const generell = { feil: "E-postadressen eller gjenopprettingskoden stemmer ikke." };
      if (!rad) return svar(400, generell);
      if (rad.sperret_til && new Date(rad.sperret_til) > new Date()) return svar(429, { feil: "For mange forsøk. Vent en time og prøv igjen." });
      if ((await hash(inn.kode ?? "")) !== rad.kode_hash) {
        const feil = rad.feil_forsok + 1;
        await admin.from("vaner_gjenoppretting").update({
          feil_forsok: feil >= 5 ? 0 : feil,
          sperret_til: feil >= 5 ? new Date(Date.now() + 3600_000).toISOString() : null,
        }).eq("user_id", rad.user_id);
        return svar(400, generell);
      }
      const { error } = await admin.auth.admin.updateUserById(rad.user_id, { password: passord });
      if (error) return svar(400, { feil: "Kunne ikke bytte passordet." });
      const kode = await lagreNyKode(rad.user_id, epost);
      return svar(200, { kode });
    }

    if (handling === "ny_kode") {
      const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
      const { data, error } = await admin.auth.getUser(token);
      if (error || !data.user?.email) return svar(401, { feil: "Du må være logget inn." });
      const kode = await lagreNyKode(data.user.id, data.user.email);
      return svar(200, { kode });
    }

    return svar(400, { feil: "Ukjent handling" });
  } catch (e) {
    console.error(e);
    return svar(500, { feil: "Noe gikk galt. Prøv igjen." });
  }
});
