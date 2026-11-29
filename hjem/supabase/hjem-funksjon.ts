// Edge-funksjonen «hjem» i Supabase-prosjektet gjoreliste.
// Holder hemmelige nøkler unna appene og videresender kall til:
//   - Home Assistant (lys, støvsuger, Tesla, musikk)   secrets: HA_URL, HA_TOKEN
//   - Julegavearket via Google Apps Script              secrets: JULEGAVE_URL, JULEGAVE_TOKEN
//   - Delte iCloud-album (bilder)                       ingen nøkkel
// Bare innloggede brukere der is_owner() er sann slipper gjennom.
// Kopi av koden som er lagt ut i Supabase. Endrer du her, deploy på nytt.

const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SB_ANON = Deno.env.get("SUPABASE_ANON_KEY")!;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function svar(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

async function erEier(auth: string | null): Promise<boolean> {
  if (!auth) return false;
  const r = await fetch(`${SB_URL}/rest/v1/rpc/is_owner`, {
    method: "POST",
    headers: { apikey: SB_ANON, Authorization: auth, "Content-Type": "application/json" },
    body: "{}",
  });
  if (!r.ok) return false;
  return (await r.json()) === true;
}

// ---------- Home Assistant ----------
const HA_DOMENER = ["light", "switch", "vacuum", "climate", "media_player", "button", "scene", "script", "lock", "cover", "sensor", "binary_sensor", "device_tracker", "number", "select"];
const HA_TJENESTER: Record<string, string[]> = {
  light: ["turn_on", "turn_off", "toggle"],
  switch: ["turn_on", "turn_off", "toggle"],
  vacuum: ["start", "pause", "stop", "return_to_base", "locate"],
  climate: ["turn_on", "turn_off", "set_temperature", "set_hvac_mode"],
  media_player: ["media_play", "media_pause", "media_play_pause", "media_next_track", "media_previous_track", "volume_set", "volume_up", "volume_down", "play_media", "turn_on", "turn_off"],
  button: ["press"],
  scene: ["turn_on"],
  script: ["turn_on"],
  cover: ["open_cover", "close_cover", "stop_cover"],
  lock: ["lock", "unlock"],
};

async function ha(sti: string, init?: RequestInit) {
  const url = Deno.env.get("HA_URL"), token = Deno.env.get("HA_TOKEN");
  if (!url || !token) return { ikkeOppsatt: true } as const;
  const r = await fetch(url.replace(/\/$/, "") + sti, {
    ...init,
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
  });
  if (!r.ok) throw new Error(`Home Assistant svarte ${r.status}`);
  return await r.json();
}

// ---------- Julegaver (Apps Script) ----------
async function julegaver(body: Record<string, unknown>) {
  const url = Deno.env.get("JULEGAVE_URL"), token = Deno.env.get("JULEGAVE_TOKEN");
  if (!url || !token) return { ikkeOppsatt: true };
  const r = await fetch(url, { method: "POST", body: JSON.stringify({ ...body, token }), redirect: "follow" });
  const t = await r.text();
  try { return JSON.parse(t); } catch { throw new Error("Julegavearket svarte ikke som forventet"); }
}

// ---------- iCloud delt album ----------
async function icloudAlbum(adresse: string) {
  const m = adresse.match(/#([A-Za-z0-9]+)/) || adresse.match(/^([A-Za-z0-9]{10,})$/);
  if (!m) throw new Error("Fant ikke album-koden i lenken");
  const token = m[1];
  let host = "p23-sharedstreams.icloud.com";
  const post = (sti: string, data: unknown) =>
    fetch(`https://${host}/${token}/sharedstreams/${sti}`, { method: "POST", headers: { "Content-Type": "text/plain" }, body: JSON.stringify(data) });
  let r = await post("webstream", { streamCtag: null });
  if (r.status === 330) {
    const j = await r.json();
    host = j["X-Apple-MMe-Host"];
    r = await post("webstream", { streamCtag: null });
  }
  if (!r.ok) throw new Error(`iCloud svarte ${r.status}`);
  const s = await r.json();
  const bilder = (s.photos || []).filter((p: any) => p.mediaAssetType !== "video").slice(-120);
  const valgt = bilder.map((p: any) => {
    const der = Object.values(p.derivatives || {}) as any[];
    der.sort((a, b) => Number(a.width) - Number(b.width));
    const d = der.find((x) => Number(x.width) >= 1600) || der[der.length - 1];
    return { guid: p.photoGuid, checksum: d?.checksum, dato: p.dateCreated, tekst: p.caption || "" };
  }).filter((x: any) => x.checksum);
  if (!valgt.length) return { tittel: s.streamName, bilder: [] };
  const r2 = await post("webasseturls", { photoGuids: valgt.map((x: any) => x.guid) });
  const a = await r2.json();
  const ut = valgt.map((x: any) => {
    const it = a.items?.[x.checksum];
    return it ? { url: `https://${it.url_location}${it.url_path}`, dato: x.dato, tekst: x.tekst } : null;
  }).filter(Boolean);
  return { tittel: s.streamName, bilder: ut };
}


// ---------- Engangs-sjekk for Claude (bare lesing) ----------
// Claude legger en kode med utløpstid i hjem_innstillinger (id «claude-sjekk») og kaller med
// headeren x-claude-kode. Koden slettes etter bruk. Gir bare navn og tilstand, aldri nøkler.
async function claudeSjekk(req: Request) {
  const SR = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const h = { apikey: SR, Authorization: `Bearer ${SR}` };
  const r = await fetch(`${SB_URL}/rest/v1/hjem_innstillinger?id=eq.claude-sjekk&select=data`, { headers: h });
  const rad = (await r.json())?.[0]?.data;
  const kode = req.headers.get("x-claude-kode");
  if (!rad || !kode || rad.kode !== kode || Date.parse(rad.utloper) < Date.now()) return svar({ feil: "Ingen tilgang" }, 403);
  await fetch(`${SB_URL}/rest/v1/hjem_innstillinger?id=eq.claude-sjekk`, { method: "DELETE", headers: h });
  const ut: Record<string, unknown> = {
    ha_url_satt: !!Deno.env.get("HA_URL"), ha_token_satt: !!Deno.env.get("HA_TOKEN"),
    julegave_satt: !!Deno.env.get("JULEGAVE_URL") && !!Deno.env.get("JULEGAVE_TOKEN"),
  };
  try {
    const st = await ha("/api/states");
    if ((st as any).ikkeOppsatt) ut.ha = "ikke oppsatt";
    else {
      const vis = ["light", "switch", "vacuum", "climate", "media_player", "button", "lock", "cover", "device_tracker"];
      const liste = (st as any[]).filter((e) => vis.includes(e.entity_id.split(".")[0]) || (e.entity_id.startsWith("sensor.") && /batter|tesla|model/i.test(e.entity_id)));
      ut.ha = liste.map((e) => ({ id: e.entity_id, navn: e.attributes?.friendly_name, state: e.state }));
      ut.antall_totalt = (st as any[]).length;
    }
  } catch (e) { ut.ha_feil = (e as Error).message; }
  return svar(ut);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const handling = new URL(req.url).pathname.split("/").filter(Boolean).pop();
    if (handling === "claude-sjekk") return await claudeSjekk(req);
    if (!(await erEier(req.headers.get("Authorization")))) return svar({ feil: "Ingen tilgang" }, 403);
    const body = req.method === "POST" ? await req.json().catch(() => ({})) : {};

    switch (handling) {
      case "ha-status": {
        const st = await ha("/api/states");
        if ((st as any).ikkeOppsatt) return svar({ ikkeOppsatt: true });
        const liste = (st as any[]).filter((e) => HA_DOMENER.includes(e.entity_id.split(".")[0]))
          .map((e) => ({ id: e.entity_id, state: e.state, navn: e.attributes?.friendly_name || e.entity_id, attr: e.attributes }));
        return svar({ entiteter: liste });
      }
      case "ha-tjeneste": {
        const { domene, tjeneste, data } = body as { domene: string; tjeneste: string; data?: Record<string, unknown> };
        if (!HA_TJENESTER[domene]?.includes(tjeneste)) return svar({ feil: "Ikke tillatt" }, 400);
        const r = await ha(`/api/services/${domene}/${tjeneste}`, { method: "POST", body: JSON.stringify(data || {}) });
        return svar({ ok: true, r });
      }
      case "julegaver":
        return svar(await julegaver({ handling: "hent" }));
      case "julegave-kjopt": {
        const { rad, kol, kjopt } = body as { rad: number; kol: number; kjopt: boolean };
        if (!Number.isInteger(rad) || !Number.isInteger(kol)) return svar({ feil: "Ugyldig celle" }, 400);
        return svar(await julegaver({ handling: "kjopt", rad, kol, verdi: !!kjopt }));
      }
      case "album":
        return svar(await icloudAlbum(String((body as any).url || "")));
      default:
        return svar({ feil: "Ukjent handling" }, 404);
    }
  } catch (e) {
    return svar({ feil: (e as Error).message }, 500);
  }
});
