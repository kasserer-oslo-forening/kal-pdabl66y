// brev-push: ekte push for Brev. Kjøres hvert minutt av pg_cron (jobben brev-push).
// Sjekker innboksene med IMAP, sender varsel med APNs for ny, ulest e-post som ikke
// fanges av en regel, og rydder bort kopien til deg selv (EgenKopi i Brev).
// Hemmeligheter: APNS_KEY_ID, APNS_KEY_P8 (Edge-funksjonen), passord/Google-token (Vault).
import { createClient } from "npm:@supabase/supabase-js@2";

const TEAM_ID = "58JTXHRBED";
const TOPIC = "no.sparhell.brev";
const GOOGLE_CLIENT_ID = "519873067283-3ncrts506266do5o4nvgafrrvbj5a5ne.apps.googleusercontent.com";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

// ---------- IMAP (bare det som trengs) ----------
type Svar = { tekst: string; literaler: string[] };

class Imap {
  private conn!: Deno.TlsConn;
  private buf = new Uint8Array(0);
  private tag = 0;
  private dec = new TextDecoder("utf-8", { fatal: false });
  private enc = new TextEncoder();
  kapabiliteter = "";

  async koble(host: string, port: number) {
    this.conn = await Deno.connectTls({ hostname: host, port });
    await this.linje(); // hilsen
  }

  private async fyll(): Promise<boolean> {
    const chunk = new Uint8Array(16384);
    const n = await this.conn.read(chunk);
    if (n === null) return false;
    const ny = new Uint8Array(this.buf.length + n);
    ny.set(this.buf);
    ny.set(chunk.subarray(0, n), this.buf.length);
    this.buf = ny;
    return true;
  }

  private async linje(): Promise<string> {
    while (true) {
      const i = this.buf.indexOf(10);
      if (i >= 0) {
        const l = this.dec.decode(this.buf.subarray(0, i)).replace(/\r$/, "");
        this.buf = this.buf.subarray(i + 1);
        return l;
      }
      if (!(await this.fyll())) throw new Error("IMAP-forbindelsen ble brutt");
    }
  }

  private async bytes(n: number): Promise<string> {
    while (this.buf.length < n) if (!(await this.fyll())) throw new Error("IMAP-forbindelsen ble brutt");
    const s = this.dec.decode(this.buf.subarray(0, n));
    this.buf = this.buf.subarray(n);
    return s;
  }

  /** Sender en kommando og returnerer de utaggede svarene. Kaster ved NO/BAD. */
  async cmd(kommando: string, skjul = false): Promise<Svar[]> {
    const t = "A" + (++this.tag);
    await this.conn.write(this.enc.encode(`${t} ${kommando}\r\n`));
    const svar: Svar[] = [];
    while (true) {
      let l = await this.linje();
      if (l.startsWith(t + " ")) {
        if (!/^\S+ OK/i.test(l)) throw new Error(skjul ? "Innloggingen ble avvist" : l.slice(t.length + 1, 200));
        return svar;
      }
      const s: Svar = { tekst: "", literaler: [] };
      while (true) {
        const m = l.match(/\{(\d+)\}$/);
        if (!m) { s.tekst += l; break; }
        s.tekst += l.slice(0, -m[0].length) + `\u0000${s.literaler.length}\u0000`;
        s.literaler.push(await this.bytes(Number(m[1])));
        l = await this.linje();
      }
      if (s.tekst.startsWith("+")) continue;
      svar.push(s);
    }
  }

  /** APPEND med literal: legger en hel e-post i en mappe (kopien i Sendt) */
  async append(mappe: string, flagg: string, melding: string) {
    const data = this.enc.encode(melding);
    const t = "A" + (++this.tag);
    await this.conn.write(this.enc.encode(`${t} APPEND ${q(mappe)} (${flagg}) {${data.length}}\r\n`));
    while (true) {
      const l = await this.linje();
      if (l.startsWith("+")) break;
      if (l.startsWith(t + " ")) throw new Error(l.slice(t.length + 1, 200));
    }
    await this.conn.write(data);
    await this.conn.write(this.enc.encode("\r\n"));
    while (true) {
      const l = await this.linje();
      if (l.startsWith(t + " ")) {
        if (!/^\S+ OK/i.test(l)) throw new Error(l.slice(t.length + 1, 200));
        return;
      }
    }
  }

  async logout() { try { await this.cmd("LOGOUT"); } catch { /* */ } try { this.conn.close(); } catch { /* */ } }
}

const q = (s: string) => '"' + s.replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';

// ---------- Overskrifter ----------
function dekodOrd(s: string): string {
  return s.replace(/(=\?[^?]+\?[bqBQ]\?[^?]*\?=)\s+(?==\?)/g, "$1").replace(/=\?([^?]+)\?([bqBQ])\?([^?]*)\?=/g, (_, cs, enc, tekst) => {
    try {
      let bytes: Uint8Array;
      if (enc.toUpperCase() === "B") bytes = Uint8Array.from(atob(tekst), (c) => c.charCodeAt(0));
      else {
        const t = tekst.replace(/_/g, " ");
        const arr: number[] = [];
        for (let i = 0; i < t.length; i++) {
          if (t[i] === "=" && /^[0-9A-Fa-f]{2}$/.test(t.slice(i + 1, i + 3))) { arr.push(parseInt(t.slice(i + 1, i + 3), 16)); i += 2; }
          else arr.push(t.charCodeAt(i));
        }
        bytes = new Uint8Array(arr);
      }
      return new TextDecoder(cs.toLowerCase() === "latin1" ? "iso-8859-1" : cs).decode(bytes);
    } catch { return tekst; }
  });
}

function overskrifter(rå: string): Record<string, string> {
  const ut: Record<string, string> = {};
  for (const l of rå.replace(/\r?\n[ \t]+/g, " ").split(/\r?\n/)) {
    const i = l.indexOf(":");
    if (i > 0) ut[l.slice(0, i).trim().toLowerCase()] = dekodOrd(l.slice(i + 1).trim());
  }
  return ut;
}

// ---------- Første linjer av teksten (forhåndsvisning i varselet, Tor 2.12.2026) ----------
function tilBytes(s: string, cte: string): Uint8Array {
  const enc = new TextEncoder();
  if (/base64/i.test(cte)) {
    let b = s.replace(/[^A-Za-z0-9+/=]/g, "");
    b = b.slice(0, b.length - (b.length % 4));
    try { return Uint8Array.from(atob(b), (c) => c.charCodeAt(0)); } catch { return new Uint8Array(); }
  }
  if (/quoted-printable/i.test(cte)) {
    const t = s.replace(/=\r?\n/g, "");
    const ut: number[] = [];
    for (let i = 0; i < t.length; i++) {
      if (t[i] === "=" && /^[0-9A-Fa-f]{2}$/.test(t.slice(i + 1, i + 3))) { ut.push(parseInt(t.slice(i + 1, i + 3), 16)); i += 2; }
      else ut.push(...enc.encode(t[i]));
    }
    return new Uint8Array(ut);
  }
  return enc.encode(s);
}

function delTekst(rå: string, ct: string, cte: string): { tekst: string; html: boolean } | null {
  if (/multipart\//i.test(ct)) {
    const grense = ct.match(/boundary="?([^";]+)"?/i)?.[1];
    if (!grense) return null;
    let reserve: { tekst: string; html: boolean } | null = null;
    for (const del of rå.split("--" + grense).slice(1)) {
      const i = del.search(/\r?\n\r?\n/);
      if (i < 0) continue;
      const h = overskrifter(del.slice(0, i));
      const funnet = delTekst(del.slice(i).replace(/^\r?\n\r?\n/, ""), h["content-type"] ?? "text/plain", h["content-transfer-encoding"] ?? "");
      if (funnet && !funnet.html) return funnet;
      reserve ??= funnet;
    }
    return reserve;
  }
  const html = /text\/html/i.test(ct);
  if (!html && !/text\/plain/i.test(ct)) return null;
  const tegnsett = ct.match(/charset="?([^";\s]+)"?/i)?.[1] ?? "utf-8";
  let tekst: string;
  try { tekst = new TextDecoder(tegnsett, { fatal: false }).decode(tilBytes(rå, cte)); }
  catch { tekst = new TextDecoder().decode(tilBytes(rå, cte)); }
  return { tekst, html };
}

function forhandsvisning(rå: string, ct: string, cte: string): string {
  const del = delTekst(rå, ct || "text/plain", cte);
  if (!del) return "";
  let t = del.tekst;
  if (del.html) {
    t = t.replace(/<(style|script|head)[\s\S]*?<\/\1>/gi, " ")
      .replace(/<blockquote[\s\S]*$/i, " ")
      .replace(/<br\s*\/?>|<\/(p|div|tr|li|h\d)>/gi, "\n")
      .replace(/<[^>]+>/g, " ")
      .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
      .replace(/&quot;/g, '"').replace(/&#39;/g, "'")
      .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(Number(n)))
      .replace(/&(aelig|oslash|aring|AElig|Oslash|Aring|eacute|hellip|ndash|mdash|rsquo|lsquo|rdquo|ldquo|laquo|raquo);/g, (_, n) => (({
        aelig: "æ", oslash: "ø", aring: "å", AElig: "Æ", Oslash: "Ø", Aring: "Å", eacute: "é", hellip: "…",
        ndash: "–", mdash: "—", rsquo: "’", lsquo: "‘", rdquo: "”", ldquo: "“", laquo: "«", raquo: "»",
      }) as Record<string, string>)[n]);
  }
  const linjer: string[] = [];
  for (const l of t.split(/\r?\n/)) {
    const x = l.trim();
    // Stopp ved sitert tekst, «… skrev:» og signaturen
    if (x.startsWith(">") || /\b(wrote|skrev|schrieb)\b.*:$/i.test(x) || /^-{2,}\s*(Original|Opprinnelig|Forwarded|Videresendt)/i.test(x) || x === "--" || /^(From|Fra):\s/i.test(x)) break;
    if (x) linjer.push(x);
  }
  const kort = linjer.join(" ").replace(/\s+/g, " ").trim();
  return kort.length > 180 ? kort.slice(0, 178).trimEnd() + "…" : kort;
}

function adresser(felt: string | undefined): { navn: string; adresse: string }[] {
  if (!felt) return [];
  const deler = felt.match(/("[^"]*"|[^,])+/g) ?? [];
  return deler.map((d) => {
    const m = d.match(/^\s*"?([^"<]*?)"?\s*<([^>]+)>/);
    if (m) return { navn: m[1].trim(), adresse: m[2].trim() };
    return { navn: "", adresse: d.trim() };
  }).filter((a) => a.adresse);
}

// ---------- Regler (samme betingelser som i Brev; uten forhåndsvisningen) ----------
type Betingelse = { field: string; op: string; value: string };
type Regel = { enabled: boolean; accountID?: string | null; match: string; conditions: Betingelse[]; action: string; folder?: string;
  actions?: string[] | null; forwardTo?: string | null; hasAttachment?: boolean | null };
type Epost = { fraNavn: string; fraAdresse: string; emne: string; mottakere: string[] };

function treffer(b: Betingelse, e: Epost): boolean {
  const nål = (b.value ?? "").trim().toLowerCase();
  if (!nål) return false;
  const høy = (b.field === "from" ? [e.fraNavn, e.fraAdresse]
    : b.field === "to" ? e.mottakere
    : b.field === "subject" ? [e.emne]
    : [e.fraNavn, e.fraAdresse, e.emne, ...e.mottakere]).map((s) => s.toLowerCase());
  switch (b.op) {
    case "contains": return høy.some((h) => h.includes(nål));
    case "notContains": return !høy.some((h) => h.includes(nål));
    case "equals": return høy.some((h) => h === nål);
    case "startsWith": return høy.some((h) => h.startsWith(nål));
    case "endsWith": return høy.some((h) => h.endsWith(nål));
  }
  return false;
}

// Ingen varsel når en regel som passer stilner, arkiverer, sletter, flytter eller merker som lest.
// Regler som krever vedlegg hoppes over her (serveren ser ikke vedleggene), så de varsler heller.
function stille(regler: Regel[], konto: string, e: Epost): boolean {
  return regler.some((r) => {
    if (!r.enabled || r.hasAttachment) return false;
    if (r.accountID && r.accountID.toLowerCase() !== konto.toLowerCase()) return false;
    const aktive = (r.conditions ?? []).filter((c) => (c.value ?? "").trim());
    if (!aktive.length) return false;
    const handlinger = r.actions && r.actions.length ? r.actions : [r.action];
    if (handlinger.includes("move") && !r.folder) return false;
    const treff = r.match === "any" ? aktive.some((c) => treffer(c, e)) : aktive.every((c) => treffer(c, e));
    return treff && handlinger.some((h) => ["silence", "markRead", "archive", "trash", "move"].includes(h));
  });
}

// Første regel som passer (samme rekkefølge som i Brev). Serveren utfører den selv når den bare
// flytter/arkiverer/sletter/merker som lest, så e-posten er borte før appen åpnes (Tor 2.12.2026).
function førsteRegel(regler: Regel[], konto: string, e: Epost): Regel | null {
  return regler.find((r) => {
    if (!r.enabled) return false;
    if (r.accountID && r.accountID.toLowerCase() !== konto.toLowerCase()) return false;
    const aktive = (r.conditions ?? []).filter((c) => (c.value ?? "").trim());
    if (!aktive.length) return false;
    return r.match === "any" ? aktive.some((c) => treffer(c, e)) : aktive.every((c) => treffer(c, e));
  }) ?? null;
}

// ---------- APNs ----------
let apnsJwt: { jwt: string; laget: number } | null = null;
const b64url = (b: Uint8Array | string) =>
  btoa(typeof b === "string" ? b : String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

async function jwt(): Promise<string> {
  if (apnsJwt && Date.now() - apnsJwt.laget < 40 * 60 * 1000) return apnsJwt.jwt;
  const pem = (Deno.env.get("APNS_KEY_P8") ?? "").replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const nøkkel = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const hode = b64url(JSON.stringify({ alg: "ES256", kid: (Deno.env.get("APNS_KEY_ID") ?? "").trim() }));
  const krav = b64url(JSON.stringify({ iss: TEAM_ID, iat: Math.floor(Date.now() / 1000) }));
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, nøkkel, new TextEncoder().encode(`${hode}.${krav}`)));
  apnsJwt = { jwt: `${hode}.${krav}.${b64url(sig)}`, laget: Date.now() };
  return apnsJwt.jwt;
}

async function push(token: string, payload: unknown, samle: string): Promise<{ ok: boolean; død: boolean; grunn?: string }> {
  const r = await fetch(`https://api.push.apple.com/3/device/${token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${await jwt()}`,
      "apns-topic": TOPIC, "apns-push-type": "alert", "apns-priority": "10",
      "apns-collapse-id": samle.slice(0, 64),
    },
    body: JSON.stringify(payload),
  });
  if (r.ok) return { ok: true, død: false };
  const tekst = await r.text();
  return { ok: false, død: r.status === 410 || /BadDeviceToken|Unregistered|DeviceTokenNotForTopic/.test(tekst), grunn: `${r.status} ${tekst}` };
}

// ---------- Google ----------
async function googleTilgang(refresh: string): Promise<string> {
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: GOOGLE_CLIENT_ID, refresh_token: refresh, grant_type: "refresh_token" }),
  });
  const j = await r.json();
  if (!j.access_token) throw new Error("Google-innloggingen må fornyes i Brev (" + (j.error ?? r.status) + ")");
  return j.access_token;
}

// ---------- SMTP (Send senere fra serveren, Tor 2.12.2026) ----------
class Smtp {
  private conn!: Deno.Conn;
  private buf = "";
  private dec = new TextDecoder();
  private enc = new TextEncoder();

  async koble(host: string, port: number) {
    this.conn = port === 465 ? await Deno.connectTls({ hostname: host, port }) : await Deno.connect({ hostname: host, port });
    await this.svar(220);
    await this.ehlo();
    if (port !== 465) {
      await this.cmd("STARTTLS", 220);
      this.conn = await Deno.startTls(this.conn as Deno.TcpConn, { hostname: host });
      this.buf = "";
      await this.ehlo();
    }
  }

  private async ehlo() { await this.cmd("EHLO brev.sparhell.no", 250); }

  private async linje(): Promise<string> {
    while (true) {
      const i = this.buf.indexOf("\n");
      if (i >= 0) { const l = this.buf.slice(0, i).replace(/\r$/, ""); this.buf = this.buf.slice(i + 1); return l; }
      const chunk = new Uint8Array(8192);
      const n = await this.conn.read(chunk);
      if (n === null) throw new Error("SMTP-forbindelsen ble brutt");
      this.buf += this.dec.decode(chunk.subarray(0, n));
    }
  }

  /** Leser et (eventuelt flerlinjers) svar og sjekker koden */
  async svar(forventet: number, skjul = false): Promise<string> {
    let alt = "";
    while (true) {
      const l = await this.linje();
      alt += l + "\n";
      if (/^\d{3} /.test(l) || /^\d{3}$/.test(l)) {
        const kode = Number(l.slice(0, 3));
        if (Math.floor(kode / 100) !== Math.floor(forventet / 100)) {
          throw new Error(skjul ? `Innloggingen ble avvist (${kode})` : `SMTP ${l.slice(0, 200)}`);
        }
        return alt;
      }
    }
  }

  async cmd(c: string, forventet: number, skjul = false) {
    await this.conn.write(this.enc.encode(c + "\r\n"));
    return await this.svar(forventet, skjul);
  }

  async send(fra: string, til: string[], melding: string) {
    await this.cmd(`MAIL FROM:<${fra}>`, 250);
    for (const t of til) await this.cmd(`RCPT TO:<${t}>`, 250);
    await this.cmd("DATA", 354);
    // Punkt først på en linje dobles (RFC 5321 4.5.2)
    const tekst = melding.replace(/\r?\n/g, "\r\n").replace(/^\./gm, "..");
    await this.conn.write(this.enc.encode(tekst + (tekst.endsWith("\r\n") ? "" : "\r\n") + ".\r\n"));
    await this.svar(250);
  }

  async lukk() { try { await this.cmd("QUIT", 221); } catch { /* */ } try { this.conn.close(); } catch { /* */ } }
}

function rfc2822(d: Date): string {
  const dager = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const mnd = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const p = (n: number) => String(n).padStart(2, "0");
  return `${dager[d.getUTCDay()]}, ${p(d.getUTCDate())} ${mnd[d.getUTCMonth()]} ${d.getUTCFullYear()} ` +
    `${p(d.getUTCHours())}:${p(d.getUTCMinutes())}:${p(d.getUTCSeconds())} +0000`;
}

type Planlagt = { id: string; konto_id: string; smtp_host: string; smtp_port: number; fra: string; mottakere: string[];
  raw: string; lagre_sendt: boolean; emne: string | null };

async function sendPlanlagt(p: Planlagt, kontoer: Konto[], enheter: string[], nøkkel: string, logg: string[]) {
  const k = kontoer.find((x) => x.konto_id.toLowerCase() === p.konto_id.toLowerCase());
  let feil: string | null = null;
  try {
    if (!k?.hemmelighet) throw new Error("Kontoen mangler innlogging på serveren – slå Ekte push av og på i Brev");
    // Datoen i e-posten blir tidspunktet den faktisk sendes
    const melding = p.raw.replace(/^Date: .*$/m, `Date: ${rfc2822(new Date())}`);
    const smtp = new Smtp();
    try {
      await smtp.koble(p.smtp_host, p.smtp_port);
      if (k.type === "gmail") {
        const tilgang = await googleTilgang(k.hemmelighet);
        await smtp.cmd("AUTH XOAUTH2 " + btoa(`user=${k.brukernavn}\x01auth=Bearer ${tilgang}\x01\x01`), 235, true);
      } else {
        // Passord med æøå: base64 av UTF-8-bytene, ikke btoa direkte
        const plain = new TextEncoder().encode(`\u0000${k.brukernavn}\u0000${k.hemmelighet}`);
        await smtp.cmd("AUTH PLAIN " + btoa(String.fromCharCode(...plain)), 235, true);
      }
      await smtp.send(p.fra, p.mottakere, melding);
    } finally {
      await smtp.lukk();
    }
    // Kopi i Sendt (Gmail lagrer selv)
    if (p.lagre_sendt) {
      const imap = new Imap();
      try {
        await imap.koble(k.imap_host, k.imap_port);
        await imap.cmd(`LOGIN ${q(k.brukernavn)} ${q(k.hemmelighet)}`, true);
        const mappe = await sendtMappe(imap);
        if (mappe) await imap.append(mappe, "\\Seen", melding.replace(/\r?\n/g, "\r\n"));
      } catch (err) {
        logg.push(`planlagt ${p.id}: sendt, men kopien i Sendt feilet: ${(err as Error).message}`);
      } finally {
        await imap.logout();
      }
    }
    logg.push(`planlagt ${p.id}: sendt`);
    const emne = p.emne?.trim() || "(uten emne)";
    // Varselet må aldri gjøre at e-posten regnes som ikke sendt (da ville den blitt sendt to ganger)
    for (const t of enheter) {
      try {
        await push(t, { aps: { alert: { title: "Sendt", body: `«${emne}» er sendt.` }, "thread-id": "brev" },
          planlagtSendt: p.id }, "sendt-" + p.id);
      } catch { /* */ }
    }
  } catch (err) {
    feil = String((err as Error)?.message ?? err).slice(0, 300);
    logg.push(`planlagt ${p.id}: ${feil}`);
  }
  await db.rpc("brev_planlagt_ferdig", { p_nokkel: nøkkel, p_id: p.id, p_feil: feil });
}

async function sendtMappe(imap: Imap): Promise<string | null> {
  const liste = await imap.cmd('LIST "" "*"');
  let reserve: string | null = null;
  for (const s of liste) {
    const m = s.tekst.match(/^\* LIST \(([^)]*)\) (?:"[^"]*"|NIL) (.+)$/i);
    if (!m) continue;
    let navn = m[2].trim();
    if (navn.startsWith("\u0000")) navn = s.literaler[Number(navn.split("\u0000")[1])];
    navn = navn.replace(/^"(.*)"$/, "$1").replace(/\\(.)/g, "$1");
    if (/\\Sent/i.test(m[1])) return navn;
    if (/^(INBOX[./])?(Sent|Sendt|Sent Items|Sent Messages|Sendte elementer)$/i.test(navn)) reserve = navn;
  }
  return reserve;
}

// ---------- Én konto ----------
type Konto = {
  konto_id: string; etikett: string; epost: string; type: "imap" | "gmail"; imap_host: string; imap_port: number;
  brukernavn: string; varsle: boolean; lyd: boolean; forhandsvisning: boolean;
  siste_uid: number | null; uidvalidity: number | null; hemmelighet: string | null;
};

async function papirkurv(imap: Imap): Promise<string | null> {
  const liste = await imap.cmd('LIST "" "*"');
  let reserve: string | null = null;
  for (const s of liste) {
    const m = s.tekst.match(/^\* LIST \(([^)]*)\) (?:"[^"]*"|NIL) (.+)$/i);
    if (!m) continue;
    let navn = m[2].trim();
    if (navn.startsWith("\u0000")) navn = s.literaler[Number(navn.split("\u0000")[1])];
    navn = navn.replace(/^"(.*)"$/, "$1").replace(/\\(.)/g, "$1");
    if (/\\Trash/i.test(m[1])) return navn;
    if (/^(INBOX[./])?(Trash|Papirkurv|Deleted Items|Deleted Messages|Slettede elementer)$/i.test(navn)) reserve = navn;
  }
  return reserve;
}

async function arkivmappe(imap: Imap, gmail: boolean): Promise<string> {
  const liste = await imap.cmd('LIST "" "*"');
  let reserve: string | null = null;
  for (const s of liste) {
    const m = s.tekst.match(/^\* LIST \(([^)]*)\) (?:"[^"]*"|NIL) (.+)$/i);
    if (!m) continue;
    let navn = m[2].trim();
    if (navn.startsWith("\u0000")) navn = s.literaler[Number(navn.split("\u0000")[1])];
    navn = navn.replace(/^"(.*)"$/, "$1").replace(/\\(.)/g, "$1");
    if (gmail ? /\\All/i.test(m[1]) : /\\Archive/i.test(m[1])) return navn;
    if (/^(INBOX[./])?(Archive|Arkiv|Archives)$/i.test(navn)) reserve = navn;
  }
  if (reserve) return reserve;
  try { await imap.cmd(`CREATE ${q("Archive")}`); } catch { /* finnes kanskje */ }
  return "Archive";
}

/** Flytter en bunke e-post fra innboksen i én kommando (med reserve for servere uten MOVE) */
async function flytt(imap: Imap, uids: number[], mappe: string) {
  if (!uids.length) return;
  const sett = uids.join(",");
  try { await imap.cmd(`UID MOVE ${sett} ${q(mappe)}`); }
  catch {
    await imap.cmd(`UID COPY ${sett} ${q(mappe)}`);
    await imap.cmd(`UID STORE ${sett} +FLAGS.SILENT (\\Deleted)`);
    try { await imap.cmd(`UID EXPUNGE ${sett}`); } catch { /* serveren mangler UIDPLUS */ }
  }
}

async function sjekk(k: Konto, enheter: string[], regler: Regel[], egenkopi: string[], nøkkel: string, logg: string[]) {
  const imap = new Imap();
  let siste: number | null = k.siste_uid, validitet: number | null = k.uidvalidity;
  try {
    if (!k.hemmelighet) throw new Error("Mangler innlogging – slå Ekte push av og på i Brev");
    await imap.koble(k.imap_host, k.imap_port);
    if (k.type === "gmail") {
      const tilgang = await googleTilgang(k.hemmelighet);
      await imap.cmd("AUTHENTICATE XOAUTH2 " + btoa(`user=${k.brukernavn}\x01auth=Bearer ${tilgang}\x01\x01`), true);
    } else {
      await imap.cmd(`LOGIN ${q(k.brukernavn)} ${q(k.hemmelighet)}`, true);
    }
    const valg = await imap.cmd("SELECT INBOX");
    const tekst = valg.map((s) => s.tekst).join("\n");
    const v = Number(tekst.match(/UIDVALIDITY (\d+)/i)?.[1] ?? 0);
    const neste = Number(tekst.match(/UIDNEXT (\d+)/i)?.[1] ?? 0);

    // Kopien til deg selv: flytt til papirkurven
    if (egenkopi.length) {
      const kriterier = egenkopi.map((m) => `HEADER Message-ID ${q(m)}`)
        .reduce((a, b) => `OR ${a} ${b}`);
      const funnet = (await imap.cmd(`UID SEARCH ${egenkopi.length === 1 ? kriterier : kriterier}`))
        .flatMap((s) => s.tekst.match(/^\* SEARCH(.*)$/i)?.[1].trim().split(/\s+/).filter(Boolean) ?? []);
      if (funnet.length) {
        const kurv = await papirkurv(imap);
        if (kurv) {
          try { await imap.cmd(`UID MOVE ${funnet.join(",")} ${q(kurv)}`); }
          catch {
            await imap.cmd(`UID COPY ${funnet.join(",")} ${q(kurv)}`);
            await imap.cmd(`UID STORE ${funnet.join(",")} +FLAGS.SILENT (\\Deleted)`);
            try { await imap.cmd(`UID EXPUNGE ${funnet.join(",")}`); } catch { /* serveren mangler UIDPLUS */ }
          }
          logg.push(`${k.etikett}: ryddet ${funnet.length} kopi(er)`);
        }
      }
    }

    if (siste === null || validitet !== v) {
      // Første gang (eller innboksen er bygget på nytt): start fra nå, ingen varsler for gammel e-post
      siste = Math.max(0, neste - 1);
      validitet = v;
    } else if (neste - 1 > siste) {
      const svar = await imap.cmd(`UID FETCH ${siste + 1}:* (UID FLAGS BODY.PEEK[HEADER.FIELDS (FROM REPLY-TO TO CC SUBJECT MESSAGE-ID REFERENCES IN-REPLY-TO DATE CONTENT-TYPE CONTENT-TRANSFER-ENCODING)])`);
      const nye: { uid: number; h: Record<string, string> }[] = [];
      let høyest = siste;
      // Regler som bare flytter, arkiverer, sletter eller merker som lest, utføres her med en gang,
      // samlet i én kommando per handling (Tor 2.12.2026). Regler med videresending, stjerne eller vedlegg tar appen.
      const arkiver: number[] = [], slett: number[] = [], lest: number[] = [];
      const flyttes = new Map<string, number[]>();
      for (const s of svar) {
        const uid = Number(s.tekst.match(/UID (\d+)/i)?.[1] ?? 0);
        if (!uid || uid <= siste) continue;
        høyest = Math.max(høyest, uid);
        const h = overskrifter(s.literaler[0] ?? "");
        const fra = adresser(h["from"])[0] ?? { navn: "", adresse: "" };
        const e: Epost = {
          fraNavn: fra.navn, fraAdresse: fra.adresse, emne: (h["subject"] ?? "").trim() || "(Uten emne)",
          mottakere: [...adresser(h["to"]), ...adresser(h["cc"])].flatMap((a) => [a.adresse, a.navn]),
        };
        const r = førsteRegel(regler, k.konto_id, e);
        const handlinger = r ? (r.actions && r.actions.length ? r.actions : [r.action]) : [];
        if (r && !r.hasAttachment && !handlinger.includes("forward") && !handlinger.includes("flag")) {
          if (handlinger.includes("trash")) { slett.push(uid); continue; }
          if (handlinger.includes("move") && r.folder) {
            flyttes.set(r.folder, [...(flyttes.get(r.folder) ?? []), uid]); continue;
          }
          if (handlinger.includes("archive")) { arkiver.push(uid); continue; }
          if (handlinger.includes("markRead")) lest.push(uid);
        }
        if (/\\Seen/i.test(s.tekst.match(/FLAGS \(([^)]*)\)/i)?.[1] ?? "")) continue;
        nye.push({ uid, h });
      }
      siste = høyest;
      try {
        if (lest.length) await imap.cmd(`UID STORE ${lest.join(",")} +FLAGS.SILENT (\\Seen)`);
        if (arkiver.length) await flytt(imap, arkiver, await arkivmappe(imap, k.type === "gmail"));
        if (slett.length) {
          const kurv = await papirkurv(imap);
          if (kurv) await flytt(imap, slett, kurv);
        }
        for (const [mappe, uids] of flyttes) await flytt(imap, uids, mappe);
        const antall = arkiver.length + slett.length + [...flyttes.values()].flat().length;
        if (antall) logg.push(`${k.etikett}: regler tok ${antall} e-post(er) ut av innboksen`);
      } catch (err) {
        logg.push(`${k.etikett}: regel feilet: ${String((err as Error)?.message ?? err).slice(0, 200)}`);
      }
      for (const { uid, h } of (k.varsle ? nye : []).slice(-5)) {
        const fra = adresser(h["from"])[0] ?? { navn: "", adresse: "" };
        const svarTil = adresser(h["reply-to"])[0]?.adresse ?? fra.adresse;
        const mid = (h["message-id"] ?? "").trim();
        if (mid && egenkopi.includes(mid)) continue;
        const emne = (h["subject"] ?? "").trim() || "(Uten emne)";
        const e: Epost = {
          fraNavn: fra.navn, fraAdresse: fra.adresse, emne,
          mottakere: [...adresser(h["to"]), ...adresser(h["cc"])].flatMap((a) => [a.adresse, a.navn]),
        };
        if (stille(regler, k.konto_id, e)) { logg.push(`${k.etikett}: regel – ingen varsel`); continue; }
        const navn = fra.navn || fra.adresse;
        const id = `${k.konto_id.toUpperCase()}-${uid}`;
        const refs = (h["references"] ?? "").split(/\s+/).filter(Boolean);
        if (mid) refs.push(mid);
        // Første linjer av teksten, så du ser hva det gjelder (Tor 2.12.2026)
        let utdrag = "";
        if (k.forhandsvisning) {
          try {
            const t = await imap.cmd(`UID FETCH ${uid} (BODY.PEEK[TEXT]<0.16000>)`);
            const rå = t.find((s) => s.literaler.length)?.literaler[0] ?? "";
            utdrag = forhandsvisning(rå, h["content-type"] ?? "text/plain", h["content-transfer-encoding"] ?? "");
          } catch { /* varsle uten utdrag */ }
        }
        const payload = {
          aps: {
            alert: !k.forhandsvisning ? { title: navn, body: `Ny e-post til ${k.etikett}` }
              : utdrag ? { title: navn, subtitle: emne, body: utdrag } : { title: navn, body: emne },
            ...(k.lyd ? { sound: "default" } : {}),
            "thread-id": "brev",   // alle Brev-varsler i én stabel (Tor 2.12.2026)
            category: "brev.mail",
            // Vekker Brev i bakgrunnen, så e-posten (med bildene) lastes ned før du åpner den (Tor 1.12.2026)
            "content-available": 1,
          },
          itemID: id, accountID: k.konto_id.toUpperCase(), uid, folder: "INBOX",
          replyTo: svarTil, senderName: navn, subject: emne,
          date: (Date.parse(h["date"] ?? "") || Date.now()) / 1000,
          ...(mid ? { messageID: mid } : {}), references: refs, push: true,
        };
        for (const t of enheter) {
          const r = await push(t, payload, "mail-" + id);
          if (r.død) await db.rpc("brev_push_fjern_enhet", { p_nokkel: nøkkel, p_token: t });
          else if (!r.ok) logg.push(`${k.etikett}: APNs ${r.grunn}`);
        }
        logg.push(`${k.etikett}: varsel for uid ${uid}`);
      }
    } else if (neste - 1 > siste) {
      siste = neste - 1;
    }
    await db.rpc("brev_push_lagre", { p_nokkel: nøkkel, p_konto: k.konto_id, p_siste_uid: siste, p_uidvalidity: validitet, p_feil: null });
  } catch (err) {
    const melding = String((err as Error)?.message ?? err).slice(0, 300);
    logg.push(`${k.etikett}: ${melding}`);
    await db.rpc("brev_push_lagre", { p_nokkel: nøkkel, p_konto: k.konto_id, p_siste_uid: null, p_uidvalidity: null, p_feil: melding });
  } finally {
    await imap.logout();
  }
}

Deno.serve(async (req) => {
  const nøkkel = (req.headers.get("x-brev-push") ?? "").trim();
  const { data, error } = await db.rpc("brev_push_hent", { p_nokkel: nøkkel });
  if (error) return new Response("nei", { status: 401 });
  if (new URL(req.url).searchParams.get("test") === "apns") {
    // Sjekker at APNs-nøkkelen virker: et gyldig nøkkelpar gir «BadDeviceToken» for et oppdiktet token
    const r = await push("0".repeat(64), { aps: { alert: "test" } }, "test");
    return new Response(JSON.stringify(r), { headers: { "content-type": "application/json" } });
  }
  // Én kjøring om gangen: cron hvert minutt og lytteren hjemme (IMAP IDLE) kan vekke samtidig.
  // Kommer et kall mens en kjøring pågår, tar den pågående én runde til (Tor 2.12.2026).
  const { data: fikk } = await db.rpc("brev_push_start", { p_nokkel: nøkkel });
  if (!fikk) return new Response(JSON.stringify({ opptatt: true }), { headers: { "content-type": "application/json" } });
  const logg: string[] = [];
  // Hent på nytt etter at låsen er tatt, så siste UID er fersk (ellers kunne et varsel komme to ganger)
  const fersk = await db.rpc("brev_push_hent", { p_nokkel: nøkkel });
  let runder = 0, enheter: string[] = data.enheter ?? [];
  let neste = fersk.error ? data : fersk.data;
  while (true) {
    runder++;
    enheter = neste.enheter ?? [];
    const regler: Regel[] = neste.regler ?? [];
    const egenkopi: string[] = (neste.egenkopi ?? []).map((e: { mid: string }) => e.mid);
    await Promise.all((neste.kontoer as Konto[]).map((k) => sjekk(k, enheter, regler, egenkopi, nøkkel, logg)));
    // Send senere: det som har passert tidspunktet sendes nå
    const { data: planlagte, error: pfeil } = await db.rpc("brev_planlagt_hent", { p_nokkel: nøkkel });
    if (pfeil) logg.push(`planlagt: ${pfeil.message}`);
    for (const p of (planlagte ?? []) as Planlagt[]) await sendPlanlagt(p, neste.kontoer as Konto[], enheter, nøkkel, logg);
    const { data: igjen } = await db.rpc("brev_push_slutt", { p_nokkel: nøkkel });
    if (!igjen) break;
    if (runder >= 5) { await db.rpc("brev_push_slutt", { p_nokkel: nøkkel }); break; }   // slipp låsen
    const ny = await db.rpc("brev_push_hent", { p_nokkel: nøkkel });
    if (ny.error) break;
    neste = ny.data;
  }
  return new Response(JSON.stringify({ enheter: enheter.length, runder, logg }), { headers: { "content-type": "application/json" } });
});
