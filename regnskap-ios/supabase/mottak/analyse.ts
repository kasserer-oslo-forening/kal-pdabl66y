// Analyse av en funnet e-post (Regnskap 0.11, Tor 5.12.2026):
// «Du påstår denne har samme sum, 580 kr, men det stemmer jo ikke. Finn en bedre, mer pålitelig måte å finne bilag på.
//  Og ha med kontekst, som at dette er en strømregning for et feriehjem som så er videresendt til kasserer i den komiteen.»
//
// Gmail-søket er bare en grovsortering (det treffer f.eks. «580,19 kWh» når vi leter etter 580,00).
// Her leser vi selv beløpene i emne, tekst og PDF-vedlegg og sjekker dem nøyaktig:
//  • Har dokumentet et hovedbeløp («Å betale», «Fakturabeløp», «Beløp kr.» …), må DET være likt banklinja.
//  • Ellers må beløpet stå som et helt beløp et sted (ikke som del av et annet tall eller en dato).
// I tillegg lages én linje kontekst: hva slags bilag, fra hvem, for hvilken periode, hvem det gjelder og hvem det er videresendt til.

/** Alle beløp i teksten, i øre. Tusenskille med mellomrom/punktum, desimal med komma/punktum, «580,-», «kr 580». */
export function belopIListe(tekst: string): number[] {
  const t = tekst.replace(/[\u00a0\u202f]/g, " ");
  const ut: number[] = [];
  const desimal = /(?<![\d.,])(\d{1,3}(?:[ .]\d{3})+|\d+)[,.](\d{2})(?![\d])(?![.,]\d)/g;
  for (const m of t.matchAll(desimal)) ut.push(Number(m[1].replace(/[ .]/g, "")) * 100 + Number(m[2]));
  for (const m of t.matchAll(/(?<![\d.,])(\d{1,3}(?:[ .]\d{3})+|\d+),-/g)) ut.push(Number(m[1].replace(/[ .]/g, "")) * 100);
  for (const m of t.matchAll(/\b(?:kr|nok)\.?\s*(\d{1,3}(?:[ .]\d{3})+|\d+)(?![\d,.])/gi)) ut.push(Number(m[1].replace(/[ .]/g, "")) * 100);
  return ut;
}

/** Hovedbeløpet i en faktura/kvittering (det som skal betales), i øre. Tom liste når vi ikke finner noe sikkert. */
export function hovedbelop(tekst: string): number[] {
  const t = tekst.replace(/[\u00a0\u202f]/g, " ");
  const ord = /(å\s*betale|beløp\s*å\s*betale|sum\s*å\s*betale|fakturabeløp|totalbeløp|totalt?\s*(?:inkl\.?\s*mva)?|sum\s*inkl\.?\s*mva|beløp|amount\s*due|total)\s*[:]?\s*(?:kr\.?|nok)?\s*[:]?\s*((?:\d{1,3}(?:[ .]\d{3})+|\d+)[,.]\d{2})(?![\d])/gi;
  const ut: number[] = [];
  for (const m of t.matchAll(ord)) ut.push(...belopIListe(m[2]));
  return [...new Set(ut)].filter((b) => b > 0);
}

export const kroner = (ore: number) => {
  const h = Math.trunc(ore / 100), o = String(ore % 100).padStart(2, "0");
  return `${String(h).replace(/\B(?=(\d{3})+(?!\d))/g, " ")},${o} kr`;
};

export type Kjent = { monster: string; hvem: string | null; gjelder: string | null };

export type Analyse = {
  treff: boolean;          // beløpet stemmer (sjekket av oss, ikke Gmail)
  sjekket: boolean;        // vi fant beløp å sjekke mot
  hoved: number | null;    // dokumentets hovedbeløp i kroner (når det er et annet enn banklinja)
  kontekst: string | null;
};

export function analyser(inn: {
  mal: number; emne: string; tekst: string; vedleggTekst: string[];
  fra: string; fraNavn: string; til: { navn: string; adresse: string }[]; kjente: Kjent[];
}): Analyse {
  const mal = Math.round(Math.abs(inn.mal) * 100);
  const alt = [inn.emne, inn.tekst, ...inn.vedleggTekst].join("\n");
  const hoved = hovedbelop(alt);
  const alle = belopIListe(alt);
  const treff = hoved.length ? hoved.includes(mal) : alle.includes(mal);
  const sjekket = hoved.length > 0 || alle.length > 0;
  // Hovedbeløpet vi viser når det ikke stemmer: det største «Å betale»-aktige beløpet (totalen)
  const annet = !treff && hoved.length ? Math.max(...hoved) / 100 : null;
  return { treff, sjekket, hoved: annet, kontekst: kontekst(inn, alt, treff ? mal : (hoved.length ? Math.max(...hoved) : null)) };
}

function kontekst(inn: Parameters<typeof analyser>[0], alt: string, belop: number | null): string | null {
  const deler: string[] = [];
  const videresendt = /^(fwd?|vs|videresendt)\s*:/i.test(inn.emne) || /-{5,}\s*(forwarded message|videresendt melding)/i.test(inn.tekst);
  // Opprinnelig avsender i en videresendt e-post («From: Fiken <…>» / «Fra: …»)
  const opprinnelig = videresendt ? inn.tekst.match(/(?:^|\n|\s)(?:From|Fra):\s*\*?([^<\n*]+?)\s*</)?.[1]?.trim() : null;
  const emne = inn.emne.replace(/^((fwd?|vs|sv|re|videresendt)\s*:\s*)+/i, "").trim();

  // Utsteder: EHF-varsel fra Fiken («Mottatt EHF-faktura fra X»), ellers «Fra X» i teksten, ellers avsender
  const ehf = emne.match(/EHF-faktura fra (.+)$/i)?.[1]?.trim();
  const utsteder = ehf ?? inn.tekst.match(/\bFra\s*\n[>\s*]*([^\n>*]{2,60})/)?.[1]?.trim() ??
    (opprinnelig && !/fiken/i.test(opprinnelig) ? opprinnelig : null) ?? (videresendt ? null : inn.fraNavn || inn.fra);

  let type = "Bilag";
  if (/\bkWh\b|nettleie|energiledd|strømavtale|spotpris|kraftpris/i.test(alt)) type = "Strømregning";
  else if (/kommunale avgifter|eiendomsskatt|renovasjon|feiing|vann og avløp/i.test(alt)) type = "Kommunale avgifter";
  else if (/forsikring/i.test(emne)) type = "Forsikring";
  else if (/kvittering|receipt|ordrebekreftelse/i.test(alt)) type = "Kvittering";
  else if (/reiseregning/i.test(alt)) type = "Reiseregning";
  else if (/utlegg|refusjon/i.test(alt)) type = "Utlegg";
  else if (/faktura|invoice|EHF/i.test(alt)) type = ehf ? "EHF-faktura" : "Faktura";

  // Hvem det er sendt til / gjelder (kjente adresser i public.regnskap_kjente_adresser)
  const sok = (s: string) => inn.kjente.find((k) => s.toLowerCase().includes(k.monster.toLowerCase()));
  let gjelder: string | null = null, hvem: string | null = null;
  for (const t of inn.til) {
    const k = sok(t.adresse) ?? sok(t.navn);
    if (k) { gjelder ??= k.gjelder; hvem ??= k.hvem; }
  }
  if (!gjelder) for (const k of inn.kjente) if (k.gjelder && new RegExp(`\\b${k.monster.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "i").test(alt)) { gjelder = k.gjelder; break; }

  let forste = type + (utsteder ? ` fra ${utsteder}` : "");
  if (gjelder) forste += ` for ${gjelder}`;
  const periode = alt.match(/(\d{2}\.\d{2}\.\d{4})\s*(?:-|–|til)?\s*(\d{2}\.\d{2}\.\d{4})/);
  if (periode && type === "Strømregning") forste += `, ${periode[1]}–${periode[2]}`;
  if (belop) forste += `, ${kroner(belop)}`;
  deler.push(forste);

  const fraKasserer = /^kasserer@/i.test(inn.fra);
  if (videresendt && fraKasserer) {
    const mottaker = hvem ?? inn.til.map((t) => t.navn || t.adresse).filter(Boolean).join(", ");
    if (mottaker) deler.push(`videresendt av deg til ${mottaker}`);
  } else if (videresendt) {
    deler.push(`videresendt av ${inn.fraNavn || inn.fra}`);
  } else if (ehf) {
    deler.push("ligger i EHF-oversikten i Fiken");
  }
  return deler.join(" · ") || null;
}
