// brev-vakt: kjøres hvert 5. minutt av pg_cron (jobben brev-vakt). Sier fra med et varsel når Brev-lytteren
// hjemme (Home Assistant-tillegget) er nede eller ikke lytter på alle innboksene, og når den er tilbake
// (Tor 2.12.2026). E-post kommer uansett: brev-push hvert minutt er reserven.
import { createClient } from "npm:@supabase/supabase-js@2";

const TEAM_ID = "58JTXHRBED";
const TOPIC = "no.sparhell.brev";
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

const b64url = (b: Uint8Array | string) =>
  btoa(typeof b === "string" ? b : String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

async function jwt(): Promise<string> {
  const pem = (Deno.env.get("APNS_KEY_P8") ?? "").replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const nøkkel = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const hode = b64url(JSON.stringify({ alg: "ES256", kid: (Deno.env.get("APNS_KEY_ID") ?? "").trim() }));
  const krav = b64url(JSON.stringify({ iss: TEAM_ID, iat: Math.floor(Date.now() / 1000) }));
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, nøkkel, new TextEncoder().encode(`${hode}.${krav}`)));
  return `${hode}.${krav}.${b64url(sig)}`;
}

Deno.serve(async (req) => {
  const nøkkel = (req.headers.get("x-brev-push") ?? "").trim();
  const { data, error } = await db.rpc("brev_vakt_sjekk", { p_nokkel: nøkkel });
  if (error) return new Response("nei", { status: 401 });
  const m = data?.melding;
  if (!m) return new Response(JSON.stringify({ ok: true }), { headers: { "content-type": "application/json" } });
  const token = await jwt();
  const svar: string[] = [];
  for (const enhet of (data.enheter ?? []) as string[]) {
    const r = await fetch(`https://api.push.apple.com/3/device/${enhet}`, {
      method: "POST",
      headers: { authorization: `bearer ${token}`, "apns-topic": TOPIC, "apns-push-type": "alert", "apns-priority": "10",
        "apns-collapse-id": "brev-vakt" },
      body: JSON.stringify({ aps: { alert: { title: m.tittel, body: m.tekst }, sound: "default", "thread-id": "brev" } }),
    });
    svar.push(`${r.status}`);
  }
  return new Response(JSON.stringify({ sendt: m.tittel, svar }), { headers: { "content-type": "application/json" } });
});
