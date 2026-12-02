// Brev-lytteren: holder en åpen IMAP-forbindelse (IDLE) til hver innboks og vekker brev-push
// i Supabase i det øyeblikket en e-post kommer (Tor 2.12.2026). Ingen pakker, bare Node.
// Nøkkelen leses fra Home Assistant-valgene (/data/options.json) eller miljøvariabelen BREV_LYTTER_NOKKEL.
import tls from "node:tls";
import fs from "node:fs";

const SUPABASE = "https://oqdjxiokzjepznvhbvkn.supabase.co";
const PUBLIC_KEY = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"; // offentlig nøkkel, som i appene
const GOOGLE_CLIENT_ID = "519873067283-3ncrts506266do5o4nvgafrrvbj5a5ne.apps.googleusercontent.com";

function nøkkel() {
  try {
    const o = JSON.parse(fs.readFileSync("/data/options.json", "utf8"));
    if (o.nokkel) return String(o.nokkel).trim();
  } catch { /* ikke i Home Assistant */ }
  return (process.env.BREV_LYTTER_NOKKEL ?? "").trim();
}
const NØKKEL = nøkkel();
if (!NØKKEL) { console.error("Mangler nøkkel (valget «nokkel» eller BREV_LYTTER_NOKKEL)."); process.exit(1); }

const logg = (...a) => console.log(new Date().toISOString().slice(0, 19).replace("T", " "), ...a);
const vent = (ms) => new Promise((r) => setTimeout(r, ms));

async function rpc(navn, body = {}) {
  const r = await fetch(`${SUPABASE}/rest/v1/rpc/${navn}`, {
    method: "POST",
    headers: { apikey: PUBLIC_KEY, authorization: `Bearer ${PUBLIC_KEY}`, "content-type": "application/json" },
    body: JSON.stringify({ p_nokkel: NØKKEL, ...body }),
  });
  if (!r.ok) throw new Error(`${navn}: ${r.status} ${(await r.text()).slice(0, 200)}`);
  const t = await r.text();
  return t ? JSON.parse(t) : null;
}

// Vekk brev-push, men samle e-post som kommer tett (ett kall per 2 sekunder)
let vekkTimer = null;
function vekk(hvem) {
  if (vekkTimer) return;
  vekkTimer = setTimeout(async () => {
    vekkTimer = null;
    try { await rpc("brev_lytter_vekk"); logg(`ny e-post (${hvem}) – brev-push vekket`); }
    catch (e) { logg("kunne ikke vekke brev-push:", e.message); }
  }, 1500);
}

async function googleTilgang(refresh) {
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: GOOGLE_CLIENT_ID, refresh_token: refresh, grant_type: "refresh_token" }),
  });
  const j = await r.json();
  if (!j.access_token) throw new Error("Google-innloggingen må fornyes i Brev (" + (j.error ?? r.status) + ")");
  return j.access_token;
}

const q = (s) => '"' + s.replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';

/** Én innboks: logg inn, velg INBOX, IDLE. Kobler til på nytt ved feil, og fornyer IDLE hvert 20. minutt. */
class Innboks {
  constructor(k) { this.k = k; this.stopp = false; this.sock = null; this.tilkoblet = false; this.feil = null; this.feilSiden = null; }

  async kjør() {
    let pause = 5000;
    while (!this.stopp) {
      try {
        await this.økt();
        pause = 5000;
      } catch (e) {
        this.tilkoblet = false;
        this.feil = `${this.k.etikett}: ${e.message}`;
        this.feilSiden ??= Date.now();
        if (this.stopp) break;
        logg(`${this.k.etikett}: ${e.message} – prøver igjen om ${pause / 1000} s`);
        await vent(pause);
        pause = Math.min(pause * 2, 5 * 60 * 1000);
      }
    }
  }

  avslutt() { this.stopp = true; try { this.sock?.destroy(); } catch { /* */ } }

  økt() {
    return new Promise((ferdig, feil) => {
      const k = this.k;
      let buf = "", tag = 0, venter = null, idler = false, fornyTimer = null, livTimer = null;
      const sock = tls.connect({ host: k.imap_host, port: k.imap_port || 993, servername: k.imap_host });
      this.sock = sock;
      sock.setEncoding("utf8");
      sock.setKeepAlive(true, 60_000);
      const slutt = (e) => {
        clearTimeout(fornyTimer); clearTimeout(livTimer);
        try { sock.destroy(); } catch { /* */ }
        e ? feil(e) : ferdig();
      };
      // Hører vi ingenting på 30 minutter, er forbindelsen død
      const liv = () => { clearTimeout(livTimer); livTimer = setTimeout(() => slutt(new Error("ingen kontakt")), 30 * 60_000); };
      const send = (cmd) => new Promise((ok, nei) => {
        const t = "L" + (++tag);
        venter = { t, ok, nei };
        sock.write(`${t} ${cmd}\r\n`);
      });
      sock.on("error", (e) => slutt(e));
      sock.on("close", () => slutt(this.stopp ? null : new Error("forbindelsen ble lukket")));
      sock.on("data", (d) => {
        liv();
        buf += d;
        let i;
        while ((i = buf.indexOf("\n")) >= 0) {
          const l = buf.slice(0, i).replace(/\r$/, "");
          buf = buf.slice(i + 1);
          if (/^\* \d+ EXISTS/i.test(l) && idler) vekk(k.etikett);
          if (l.startsWith("+") && idler) continue;
          if (venter && l.startsWith(venter.t + " ")) {
            const v = venter; venter = null;
            /^\S+ OK/i.test(l) ? v.ok(l) : v.nei(new Error(l.slice(v.t.length + 1, 200)));
          }
        }
      });
      sock.once("secureConnect", async () => {
        try {
          liv();
          if (k.type === "gmail") {
            const tilgang = await googleTilgang(k.hemmelighet);
            await send("AUTHENTICATE XOAUTH2 " + Buffer.from(`user=${k.brukernavn}\x01auth=Bearer ${tilgang}\x01\x01`).toString("base64"));
          } else {
            await send(`LOGIN ${q(k.brukernavn)} ${q(k.hemmelighet ?? "")}`).catch(() => { throw new Error("innloggingen ble avvist"); });
          }
          await send("SELECT INBOX");
          this.tilkoblet = true;
          this.feil = null;
          this.feilSiden = null;
          logg(`${k.etikett}: lytter`);
          // Gmail-tilgangen varer en time: start en ny økt etter 50 minutter
          const øktSlutt = Date.now() + (k.type === "gmail" ? 50 : 24 * 60) * 60_000;
          while (!this.stopp && Date.now() < øktSlutt) {
            idler = true;
            const idle = send("IDLE");
            await new Promise((r) => { fornyTimer = setTimeout(r, 20 * 60_000); });
            sock.write("DONE\r\n");
            await idle;
            idler = false;
          }
          await send("LOGOUT").catch(() => {});
          slutt();
        } catch (e) { slutt(e); }
      });
    });
  }
}

let aktive = new Map();   // konto_id → Innboks
let sist = "";

async function oppdaterKontoer() {
  const kontoer = (await rpc("brev_lytter_kontoer")) ?? [];
  const nøkler = JSON.stringify(kontoer.map((k) => [k.konto_id, k.imap_host, k.brukernavn, k.hemmelighet]));
  if (nøkler === sist) return;
  sist = nøkler;
  for (const i of aktive.values()) i.avslutt();
  aktive = new Map();
  for (const k of kontoer) {
    if (!k.hemmelighet) { logg(`${k.etikett}: mangler innlogging – slå Ekte push av og på i Brev`); continue; }
    const i = new Innboks(k);
    aktive.set(k.konto_id, i);
    i.kjør();
  }
  logg(`${aktive.size} innboks(er)`);
}

// Livstegn hvert 5. minutt. Kommer det ikke (Home Assistant nede), eller lytter den ikke på alle innboksene,
// sender brev-vakt deg et varsel (Tor 2.12.2026).
setInterval(async () => {
  const alle = [...aktive.values()];
  // En innboks regnes som nede først når den har vært uten forbindelse i over 5 minutter (korte brudd er vanlige)
  const nede = alle.filter((i) => !i.tilkoblet && i.feilSiden && Date.now() - i.feilSiden > 5 * 60_000);
  const feil = nede.map((i) => i.feil).filter(Boolean).join("; ") || null;
  try { await rpc("brev_lytter_puls", { p_tilkoblet: alle.length - nede.length, p_totalt: alle.length, p_feil: feil }); }
  catch (e) { logg("livstegn feilet:", e.message); }
}, 5 * 60_000);

logg("Brev-lytteren starter");
while (true) {
  try { await oppdaterKontoer(); } catch (e) { logg("kunne ikke hente kontoene:", e.message); }
  await vent(30 * 60_000);   // nye kontoer eller passord fanges opp innen en halvtime
}
