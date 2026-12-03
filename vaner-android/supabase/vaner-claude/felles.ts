// Felles for vaner-claude og vaner-agent (Tor 03.12.2026):
// Elisabeth skal bare høre om nye funksjoner etter at de er installert hos henne.
// Til da får hun bare beskjed om at det finnes en ny oppdatering, og en knapp for å hente den.

/** Versjoner som «0.10» og «0.9» sammenlignes tall for tall. «0.4 (11)» leses som 0.4. */
export function sammenlign(a: string, b: string): number {
  const tall = (s: string) => s.split(" ")[0].split(".").map((x) => parseInt(x) || 0);
  const x = tall(a), y = tall(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const c = (x[i] ?? 0) - (y[i] ?? 0);
    if (c !== 0) return c;
  }
  return 0;
}

/** Fra denne versjonen viser appen knappen «Hent oppdateringen» under Claude-meldinger med knapp = 'oppdater'. */
export const KNAPP_FRA = "0.6.5";

export function oppdateringTekst(hennes: string | null): { tekst: string; knapp: string | null } {
  if (hennes && sammenlign(hennes, KNAPP_FRA) >= 0) {
    return { tekst: "Det har kommet en ny oppdatering av Vaner. Trykk på knappen under for å hente den.", knapp: "oppdater" };
  }
  return { tekst: "Det har kommet en ny oppdatering av Vaner. Åpne Play Butikk, søk etter Vaner og trykk Oppdater for å hente den.", knapp: null };
}
