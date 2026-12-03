// Brev: spamfilter for e-post som bare ligger hos Sparhell.no (Tor 3.12.2026).
//
// Webhotellet sender kopi av alt til tor@sparhell.no videre til Gmail TorSparhell. Google legger svindel i
// Søppelpost eller tar ikke imot den i det hele tatt. Det siste merker verken Tor eller Brev, så svindelen
// blir liggende som «Bare i Sparhell.no». Denne funksjonen sjekker e-post i sparhell-innboksen som er minst
// 5 minutter gammel:
//   1. Finnes kopien i Gmail (innboks, arkiv eller papirkurv)? → vanlig e-post, ingenting gjøres.
//   2. Ligger kopien i Gmails Søppelpost? → Googles dom gjelder: sparhell-kopien flyttes til Søppelpost.
//   3. Finnes den ikke i Gmail? → Claude Haiku vurderer avsender, lenker og tekst. Spam med sikkerhet
//      ≥ 80 flyttes til Søppelpost hos sparhell og vises aldri i innboksen.
// Hver natt (?kontroll=1) ser Claude Sonnet grundigere på Haikus dommer fra siste døgn: feil spam flyttes
// tilbake til innboksen, og spam Haiku slapp gjennom flyttes til Søppelpost.
// Alt føres i tabellen brev_spam_logg (dom, grunn, tokenbruk), så kostnad og treffsikkerhet kan vurderes.
// Kalles av cron (brev-spam hvert 2. minutt, brev-spam-kontroll om natta) med samme nøkkel som brev-push.
// Claude-nøkkelen ligger i hemmeligheten ANTHROPIC_API_KEY. Aldri i appen.
import { createClient } from "npm:@supabase/supabase-js@2";

const GOOGLE_CLIENT_ID = "519873067283-3ncrts506266do5o4nvgafrrvbj5a5ne.apps.googleusercontent.com";
const HAIKU = "claude-haiku-5-5";
const SONNET = "claude-sonnet-5-5";
const GRENSE = 80;          // Haiku: så sikker må den være før e-posten flyttes
const KONTROLL_GRENSE = 90; // Sonnet: så sikker må den være for å flytte noe Haiku slapp gjennom
const VENT_MIN = 5;         // minutter Gmail-kopien får på seg før vi regner e-posten som «bare i sparhell»
const MAKS_PER_RUNDE = 15;

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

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

// ---------- Hjelpere ----------
type Konto = { konto_id: string; etikett: string; type: "imap" | "gmail"; imap_host: string; imap_port: number;
  brukernavn: string; hemmelighet: string | null };

async function logginn(k: Konto): Promise<Imap> {
  if (!k.hemmelighet) throw new Error(`${k.etikett}: mangler innlogging`);
  const imap = new Imap();
  await imap.koble(k.imap_host, k.imap_port);
  if (k.type === "gmail") {
    const tilgang = await googleTilgang(k.hemmelighet);
    await imap.cmd("AUTHENTICATE XOAUTH2 " + btoa(`user=${k.brukernavn}\x01auth=Bearer ${tilgang}\x01\x01`), true);
  } else {
    await imap.cmd(`LOGIN ${q(k.brukernavn)} ${q(k.hemmelighet)}`, true);
  }
  return imap;
}

/** Spesialmappe (\Junk, \All, \Trash) med reserve på vanlige navn */
async function mappe(imap: Imap, attr: RegExp, navnRe: RegExp): Promise<string | null> {
  const liste = await imap.cmd('LIST "" "*"');
  let reserve: string | null = null;
  for (const s of liste) {
    const m = s.tekst.match(/^\* LIST \(([^)]*)\) (?:"[^"]*"|NIL) (.+)$/i);
    if (!m) continue;
    let navn = m[2].trim();
    if (navn.startsWith("\u0000")) navn = s.literaler[Number(navn.split("\u0000")[1])];
    navn = navn.replace(/^"(.*)"$/, "$1").replace(/\\(.)/g, "$1");
    if (attr.test(m[1])) return navn;
    if (!reserve && navnRe.test(navn)) reserve = navn;
  }
  return reserve;
}
const søppelRe = /^(INBOX[./])?(Junk|Spam|Søppelpost|Junk E-mail|\[Gmail\]\/Spam)$/i;

async function søk(imap: Imap, mid: string): Promise<number[]> {
  const svar = await imap.cmd(`UID SEARCH HEADER Message-ID ${q(mid)}`);
  return svar.flatMap((s) => s.tekst.match(/^\* SEARCH(.*)$/i)?.[1].trim().split(/\s+/).filter(Boolean).map(Number) ?? []);
}

const imapDato = (d: Date) => `${d.getUTCDate()}-${["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"][d.getUTCMonth()]}-${d.getUTCFullYear()}`;

function rentTekst(rå: string, ct: string, cte: string): { tekst: string; lenker: string[] } {
  const del = delTekst(rå, ct || "text/plain", cte);
  if (!del) return { tekst: "", lenker: [] };
  let t = del.tekst;
  const lenker = new Set<string>();
  for (const m of t.matchAll(/https?:\/\/([^\/\s"'<>)]+)/gi)) lenker.add(m[1].toLowerCase());
  if (del.html) {
    t = t.replace(/<(style|script|head)[\s\S]*?<\/\1>/gi, " ")
      .replace(/<br\s*\/?>|<\/(p|div|tr|li|h\d)>/gi, "\n").replace(/<[^>]+>/g, " ")
      .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
      .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(Number(n)));
  }
  t = t.replace(/[ \t]+/g, " ").replace(/\n\s*\n+/g, "\n").trim();
  return { tekst: t.slice(0, 3000), lenker: [...lenker].slice(0, 25) };
}

type Hentet = { h: Record<string, string>; råHode: string; tekst: string; lenker: string[] };
async function hent(imap: Imap, uid: number): Promise<Hentet | null> {
  const svar = await imap.cmd(`UID FETCH ${uid} (BODY.PEEK[HEADER] BODY.PEEK[TEXT]<0.60000>)`);
  const s = svar.find((x) => x.literaler.length >= 1);
  if (!s) return null;
  const råHode = s.literaler[0] ?? "";
  const h = overskrifter(råHode);
  const { tekst, lenker } = rentTekst(s.literaler[1] ?? "", h["content-type"] ?? "text/plain", h["content-transfer-encoding"] ?? "");
  return { h, råHode, tekst, lenker };
}

// ---------- Claude ----------
const SYSTEM = `Du vurderer om én e-post er spam eller svindel. Mottakeren er en privatperson i Norge (tor@sparhell.no) som også har verv i en fagforening og lager egne apper. Han får e-post fra kolleger, fagforeningen, regnskap og leverandører, Apple og GitHub, banker og butikker han bruker, og nyhetsbrev han har meldt seg på.

E-posten kom fram til hans eget webhotell, men kopien som sendes videre til Gmail kom aldri fram der. Det skjer ofte med svindel, men ekte e-post kan også bli borte slik, så det alene er ikke bevis.

Spam er: svindel og phishing (avsendernavnet utgir seg for et kjent firma eller en tjeneste, men adressen, svar-til eller lenkene hører ikke til firmaet; falske varsler om konto, betaling, lagringsplass, pakker, BankID, skatt), uønsket reklame fra ukjente, og ondsinnede vedlegg eller lenker.
Ikke spam er: ekte nyhetsbrev, kvitteringer, varsler og masete reklame fra ekte avsendere (domenet passer med firmaet), og e-post fra personer.

Se særlig på om avsenderdomenet, Return-Path, DKIM-domenet og lenkene passer med den avsenderen e-posten utgir seg for å være. Gi sikkerhet 0–100 for at e-posten er spam. Er du i tvil, sett lav sikkerhet – det er mye verre å gjemme bort ekte e-post enn å slippe gjennom én spam.`;

const VERKTOY = {
  name: "dom",
  description: "Dommen over e-posten",
  input_schema: {
    type: "object",
    properties: {
      spam: { type: "boolean", description: "true hvis spam eller svindel" },
      sikkerhet: { type: "integer", description: "0–100: hvor sikker du er på at det er spam" },
      grunn: { type: "string", description: "Kort begrunnelse på norsk, én setning" },
    },
    required: ["spam", "sikkerhet", "grunn"],
  },
};

type Dom = { spam: boolean; sikkerhet: number; grunn: string; inn: number; ut: number };
async function vurder(modell: string, e: Hentet): Promise<Dom> {
  const nokkel = Deno.env.get("ANTHROPIC_API_KEY");
  if (!nokkel) throw new Error("ANTHROPIC_API_KEY mangler");
  const dkim = [...e.råHode.matchAll(/DKIM-Signature:[\s\S]*?\bd=([^;\s]+)/gi)].map((m) => m[1]).join(", ");
  const melding = `Fra: ${e.h["from"] ?? ""}
Svar til: ${e.h["reply-to"] ?? "(samme)"}
Return-Path: ${e.h["return-path"] ?? ""}
DKIM-domene: ${dkim || "(ingen)"}
Til: ${e.h["to"] ?? ""}
Emne: ${e.h["subject"] ?? ""}
Dato: ${e.h["date"] ?? ""}
Webhotellets spamfilter (SpamAssassin, grense 5): ${e.h["x-spam-status"] ?? "(ukjent)"}
Domener i lenkene: ${e.lenker.join(", ") || "(ingen)"}

Teksten (forkortet):
${e.tekst || "(tom)"}`;
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": nokkel, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({
      // Sonnet 5.5 tillater ikke tvunget verktøyvalg, så den får «auto» og beskjed i systemteksten
      model: modell, max_tokens: modell === HAIKU ? 300 : 2000, system: SYSTEM + "\n\nSvar alltid ved å bruke verktøyet «dom».", tools: [VERKTOY],
      tool_choice: modell === HAIKU ? { type: "tool", name: "dom" } : { type: "auto" },
      messages: [{ role: "user", content: melding }],
    }),
  });
  if (!r.ok) throw new Error(`Claude svarte ${r.status}: ${(await r.text()).slice(0, 200)}`);
  const j = await r.json();
  const bruk = (j.content ?? []).find((c: { type: string }) => c.type === "tool_use");
  if (!bruk) throw new Error("Claude ga ingen dom");
  return { spam: !!bruk.input.spam, sikkerhet: Number(bruk.input.sikkerhet) || 0, grunn: String(bruk.input.grunn ?? "").slice(0, 300),
    inn: j.usage?.input_tokens ?? 0, ut: j.usage?.output_tokens ?? 0 };
}

async function flytt(imap: Imap, uid: number, til: string, sett: boolean) {
  await imap.cmd(`UID STORE ${uid} ${sett ? "+" : "-"}FLAGS.SILENT (\\Seen)`);
  try { await imap.cmd(`UID MOVE ${uid} ${q(til)}`); }
  catch {
    await imap.cmd(`UID COPY ${uid} ${q(til)}`);
    await imap.cmd(`UID STORE ${uid} +FLAGS.SILENT (\\Deleted)`);
    try { await imap.cmd(`UID EXPUNGE ${uid}`); } catch { /* serveren mangler UIDPLUS */ }
  }
}

// ---------- Første sjekk (hvert 2. minutt) ----------
async function førsteSjekk(kontoer: Konto[], logg: string[]) {
  const sp = kontoer.find((k) => k.type === "imap" && /sparhell/i.test(k.brukernavn));
  if (!sp) { logg.push("fant ikke sparhell-kontoen"); return; }
  const gmails = kontoer.filter((k) => k.type === "gmail");
  const imap = await logginn(sp);
  const gmailTilkoblinger: { k: Konto; imap: Imap }[] = [];
  try {
    await imap.cmd("SELECT INBOX");
    const fra = new Date(Date.now() - 2 * 86400000);
    const uids = (await imap.cmd(`UID SEARCH SINCE ${imapDato(fra)}`))
      .flatMap((s) => s.tekst.match(/^\* SEARCH(.*)$/i)?.[1].trim().split(/\s+/).filter(Boolean).map(Number) ?? []);
    if (!uids.length) return;
    const svar = await imap.cmd(`UID FETCH ${uids.join(",")} (UID INTERNALDATE BODY.PEEK[HEADER.FIELDS (MESSAGE-ID FROM SUBJECT)])`);
    const grense = Date.now() - VENT_MIN * 60000;
    const alle: { uid: number; mid: string; fra: string; emne: string; mottatt: Date }[] = [];
    for (const s of svar) {
      const uid = Number(s.tekst.match(/UID (\d+)/i)?.[1] ?? 0);
      const mottatt = new Date(s.tekst.match(/INTERNALDATE "([^"]+)"/i)?.[1] ?? "");
      const h = overskrifter(s.literaler[0] ?? "");
      const mid = (h["message-id"] ?? "").trim();
      if (!uid || !mid || isNaN(+mottatt) || +mottatt > grense) continue;
      alle.push({ uid, mid, fra: h["from"] ?? "", emne: h["subject"] ?? "", mottatt });
    }
    if (!alle.length) return;
    // Gamle plassholdere (kjøring som døde) tas på nytt
    await db.from("brev_spam_logg").delete().eq("kilde", "venter").lt("opprettet", new Date(Date.now() - 15 * 60000).toISOString());
    const { data: kjente } = await db.from("brev_spam_logg").select("message_id").in("message_id", alle.map((a) => a.mid));
    const kjent = new Set((kjente ?? []).map((r: { message_id: string }) => r.message_id));
    const nye = alle.filter((a) => !kjent.has(a.mid)).slice(0, MAKS_PER_RUNDE);
    if (!nye.length) return;

    // Plassholder per e-post: hindrer at to kjøringer vurderer den samme
    const mine: typeof nye = [];
    for (const a of nye) {
      const { data } = await db.from("brev_spam_logg").upsert({ message_id: a.mid, fra: a.fra.slice(0, 300), emne: a.emne.slice(0, 300),
        mottatt: a.mottatt.toISOString(), kilde: "venter" }, { onConflict: "message_id", ignoreDuplicates: true }).select("id");
      if (data && data.length) mine.push(a);
    }
    if (!mine.length) return;

    // Hvor ligger kopien i Gmail?
    const iGmailSpam = new Set<string>(), iGmail = new Set<string>();
    try {
      for (const g of gmails) {
        const gi = await logginn(g);
        gmailTilkoblinger.push({ k: g, imap: gi });
        const søppel = await mappe(gi, /\\Junk/i, søppelRe);
        const alleMapper = [await mappe(gi, /\\All/i, /^\[Gmail\]\/All Mail$/i), await mappe(gi, /\\Trash/i, /^\[Gmail\]\/Trash$/i)]
          .filter((x): x is string => !!x);
        if (søppel) {
          await gi.cmd(`EXAMINE ${q(søppel)}`);
          for (const a of mine) if ((await søk(gi, a.mid)).length) iGmailSpam.add(a.mid);
        }
        for (const m of alleMapper) {
          await gi.cmd(`EXAMINE ${q(m)}`);
          for (const a of mine) if (!iGmailSpam.has(a.mid) && (await søk(gi, a.mid)).length) iGmail.add(a.mid);
        }
      }
    } catch (err) {
      // Uten Gmail kan vi ikke vite om e-posten bare ligger hos sparhell: prøv igjen neste runde
      await db.from("brev_spam_logg").delete().eq("kilde", "venter").in("message_id", mine.map((a) => a.mid));
      logg.push(`Gmail-sjekken feilet: ${String((err as Error)?.message ?? err).slice(0, 200)}`);
      return;
    }

    const søppelSp = (await mappe(imap, /\\Junk/i, søppelRe)) ?? "INBOX.Junk";
    await imap.cmd("SELECT INBOX");
    for (const a of mine) {
      try {
        if (iGmailSpam.has(a.mid)) {
          await flytt(imap, a.uid, søppelSp, true);
          await db.from("brev_spam_logg").update({ kilde: "google_spam", dom: "spam", sikkerhet: 100, flyttet: true,
            grunn: "Google la Gmail-kopien i Søppelpost" }).eq("message_id", a.mid);
          logg.push(`google_spam: ${a.emne.slice(0, 60)}`);
          continue;
        }
        if (iGmail.has(a.mid)) {
          await db.from("brev_spam_logg").update({ kilde: "gmail", dom: "ok" }).eq("message_id", a.mid);
          continue;
        }
        const e = await hent(imap, a.uid);
        if (!e) { await db.from("brev_spam_logg").delete().eq("message_id", a.mid); continue; }
        const d = await vurder(HAIKU, e);
        const spam = d.spam && d.sikkerhet >= GRENSE;
        if (spam) await flytt(imap, a.uid, søppelSp, true);
        await db.from("brev_spam_logg").update({ kilde: "haiku", dom: spam ? "spam" : "ok", sikkerhet: d.spam ? d.sikkerhet : 100 - d.sikkerhet,
          grunn: d.grunn, modell: HAIKU, tokens_inn: d.inn, tokens_ut: d.ut, flyttet: spam }).eq("message_id", a.mid);
        logg.push(`haiku ${spam ? "SPAM" : "ok"} (${d.sikkerhet}): ${a.emne.slice(0, 60)}`);
      } catch (err) {
        const melding = String((err as Error)?.message ?? err).slice(0, 300);
        await db.from("brev_spam_logg").delete().eq("message_id", a.mid);   // prøv igjen neste runde
        logg.push(`feil (${a.emne.slice(0, 40)}): ${melding}`);
      }
    }
  } finally {
    await imap.logout();
    for (const g of gmailTilkoblinger) await g.imap.logout();
  }
}

// ---------- Kontroll med Sonnet (hver natt) ----------
async function kontroll(kontoer: Konto[], logg: string[]) {
  const sp = kontoer.find((k) => k.type === "imap" && /sparhell/i.test(k.brukernavn));
  if (!sp) return;
  const { data: rader } = await db.from("brev_spam_logg").select("message_id, dom, emne")
    .eq("kilde", "haiku").is("kontrollert", null).gt("opprettet", new Date(Date.now() - 7 * 86400000).toISOString()).limit(40);
  if (!rader?.length) { logg.push("ingenting å kontrollere"); return; }
  const imap = await logginn(sp);
  try {
    const søppelSp = (await mappe(imap, /\\Junk/i, søppelRe)) ?? "INBOX.Junk";
    for (const r of rader as { message_id: string; dom: string; emne: string }[]) {
      try {
        const fraMappe = r.dom === "spam" ? søppelSp : "INBOX";
        await imap.cmd(`SELECT ${q(fraMappe)}`);
        const uid = (await søk(imap, r.message_id)).pop();
        if (!uid) {   // Tor har flyttet, arkivert eller slettet den selv
          await db.from("brev_spam_logg").update({ kontrollert: new Date().toISOString(), kontroll_grunn: "ikke funnet (flyttet av Tor?)" }).eq("message_id", r.message_id);
          continue;
        }
        const e = await hent(imap, uid);
        if (!e) continue;
        const d = await vurder(SONNET, e);
        let angret = false, flyttet: boolean | undefined;
        if (r.dom === "spam" && !d.spam) {
          await flytt(imap, uid, "INBOX", false);   // tilbake, ulest
          angret = true;
          logg.push(`ANGRET: ${r.emne?.slice(0, 60)}`);
        } else if (r.dom === "ok" && d.spam && d.sikkerhet >= KONTROLL_GRENSE) {
          await flytt(imap, uid, søppelSp, true);
          flyttet = true;
          logg.push(`sonnet fant spam: ${r.emne?.slice(0, 60)}`);
        }
        await db.from("brev_spam_logg").update({
          kontroll_dom: d.spam ? "spam" : "ok", kontroll_grunn: `${d.sikkerhet}: ${d.grunn}`, kontroll_modell: SONNET,
          kontroll_tokens_inn: d.inn, kontroll_tokens_ut: d.ut, kontrollert: new Date().toISOString(), angret,
          ...(flyttet ? { flyttet: true } : {}),
        }).eq("message_id", r.message_id);
      } catch (err) {
        logg.push(`kontroll feilet (${r.emne?.slice(0, 40)}): ${String((err as Error)?.message ?? err).slice(0, 200)}`);
      }
    }
  } finally {
    await imap.logout();
  }
}

Deno.serve(async (req) => {
  const nøkkel = (req.headers.get("x-brev-push") ?? "").trim();
  const { data, error } = await db.rpc("brev_push_hent", { p_nokkel: nøkkel });
  if (error) return new Response("nei", { status: 401 });
  const logg: string[] = [];
  try {
    if (new URL(req.url).searchParams.get("kontroll")) await kontroll(data.kontoer as Konto[], logg);
    else await førsteSjekk(data.kontoer as Konto[], logg);
  } catch (err) {
    logg.push(String((err as Error)?.message ?? err).slice(0, 300));
  }
  return new Response(JSON.stringify({ logg }), { headers: { "content-type": "application/json" } });
});
