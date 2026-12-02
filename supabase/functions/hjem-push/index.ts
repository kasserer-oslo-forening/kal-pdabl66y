// hjem-push: varsel til Hjem på iPhone/iPad når noen legger igjen en beskjed eller legger noe på en liste.
// Kalles av triggerne hjem_push_beskjed og hjem_push_liste (pg_net). APNs-nøklene er de samme som for Brev.
import { createClient } from "npm:@supabase/supabase-js@2";

const TEAM_ID = "58JTXHRBED";
const TOPIC = "no.sparhell.hjem";
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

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

type Enhet = { token: string; hvem: string };

Deno.serve(async (req) => {
  const nøkkel = (req.headers.get("x-hjem-push") ?? "").trim();
  const { data, error } = await db.rpc("hjem_push_mottakere", { p_nokkel: nøkkel });
  if (error) return new Response("nei", { status: 401 });
  const enheter = (data ?? []) as Enhet[];
  const { tabell, rad } = await req.json();

  let tittel = "", tekst = "", mottakere: Enhet[] = [], samle = "";
  if (tabell === "hjem_beskjed") {
    if (rad.arkivert) return new Response("ok");
    mottakere = enheter.filter((e) => rad.til === e.hvem || (rad.til === "Alle" && rad.fra !== e.hvem));
    tittel = `Beskjed fra ${rad.fra ?? "noen"}`;
    tekst = (rad.tekst ?? "").trim() || "Ny tegning";
    samle = "beskjed-" + rad.id;
  } else if (tabell === "hjem_liste") {
    if (rad.done) return new Response("ok");
    mottakere = enheter.filter((e) => (rad.laget_av ?? "") !== e.hvem);
    tittel = rad.liste === "handle" ? "Handlelista" : "Huskelista";
    tekst = `${rad.laget_av ?? "Noen"} la til: ${rad.tekst ?? ""}`;
    samle = "liste-" + rad.id;
  } else {
    return new Response("ukjent", { status: 400 });
  }
  if (!mottakere.length) return new Response("ingen mottakere");

  const token = await jwt();
  const resultat: string[] = [];
  for (const e of mottakere) {
    const r = await fetch(`https://api.push.apple.com/3/device/${e.token}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${token}`, "apns-topic": TOPIC, "apns-push-type": "alert",
        "apns-priority": "10", "apns-collapse-id": samle.slice(0, 64),
      },
      body: JSON.stringify({
        aps: { alert: { title: tittel, body: tekst.slice(0, 200) }, sound: "default", "thread-id": tabell },
        tabell, id: rad.id,
      }),
    });
    if (r.ok) { resultat.push("ok"); continue; }
    const t = await r.text();
    if (r.status === 410 || /BadDeviceToken|Unregistered|DeviceTokenNotForTopic/.test(t)) {
      await db.rpc("hjem_push_fjern", { p_nokkel: nøkkel, p_token: e.token });
    }
    resultat.push(`${r.status} ${t}`);
  }
  return new Response(JSON.stringify(resultat), { headers: { "content-type": "application/json" } });
});
