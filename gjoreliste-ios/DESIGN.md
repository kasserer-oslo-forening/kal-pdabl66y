# Design – Gjøreliste

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** grønn (`accent`, mørk skogsgrønn). **Nettsiden `gjoreliste/` skal alltid være lik appen** i funksjon og design.

## Hva appen er for (Tor 30.11.2026)
- Gjøreliste skal være **leken og gamified**. Hovedpoenget er at Tor ser hvor mye han har fått gjort, og at **det store tallet går opp**. Det motiverer ham.
- Den skal være **hyggelig å åpne, ikke stressende**. Ingen store røde tall, ingen skremmende lister over alt som ikke er gjort.

## Vedtatt
- **Brikkene under poengtallet** (dager på rad, gjort, ukas beste) står alltid på én lav linje og ruller sideveis – aldri stablet (Tor 1.12.2026).
- **Toppen (Tor 30.11 kl. 22:48):** Variant **A «Poengtavla»** er standard: hilsen, stort poengtall, «+N» som spretter opp ved avkryssing, tykk fremdriftsstripe, brikker for streak, antall gjort og rekord. Variant **B «Dagens strekning»** (tog som kjører mot dagsmålet, stasjon hver 25. poeng) skal kunne velges i Innstillinger. Når dagsmålet nås, blir toppen grønn med konfetti i begge variantene («alt etter målet er bonus»). Utkastene ligger i design-rapporten. Ikke gjør toppen mindre, og ikke slå den sammen med tittelen.
- **Radene viser bonuspoengene (+25), ikke 1–5-tallet** (Tor 1.12.2026: det mest dopaminvennlige). Viktighet 4–5 har fylt grønn kapsel, resten lys grønn. Trykk på kapselen for å endre viktigheten. Ingen rødt eller oransje.
- Gjøremål og husarbeid kan vises i hver sin liste eller samlet (innstilling `tody_samlet`). **Standard er hver sin seksjon på samme skjerm**: gjøremålene først, så husarbeid fra Tody under. Husarbeid må aldri fortrenge viktige gjøremål som e-poster som skal besvares. Husarbeid gir poeng til det store tallet.
- Husarbeid-knappene (oppvask, klesvask, søppel) ligger i verktøylinja og havner i søylen på Duo. De skal være SF Symbols med systemets `.badge()`, ikke bilder tegnet med `UIGraphicsImageRenderer`.
- «Ny oppgave» er uthevet nederst i søylen.
- Å huke av: sirkelen fylles med farge og gir suksesshaptikk, raden blir stående ca. ett sekund, så klapper den sammen. Angre i 6 sekunder.
- Indre skjerm: sidepanel med lister (I dag, Husarbeid, Venter på, Senere, prosjekter), som Påminnelser.

## Ikke gjør
- Ikke vis rødt, «forsinket i X dager» eller andre ting som lager dårlig samvittighet.
- Ikke fjern poengtallet eller gjør det mindre fremtredende uten Tors OK.

## Bygget 1.12.2026
- **Kompakt liste (Tor 1.12.2026, forslag A):** oppgavene i litt mindre skrift (`.subheadline`) og maks to linjer. Ingen fast tekstfelt i lista: «Ny oppgave» nederst i søylen åpner et lite ark (Retur = legg til, «Neste», «Gjort med en gang»). Toppen skal ikke endres.
- **Innstillingen «Første oppgave stor»** (`forste_stor`, forslag C): den viktigste står øverst under «Neste» med hele teksten i `.headline`.
- **Indre skjerm:** `NavigationSplitView` med tre kolonner som Påminnelser – sidepanel med poengtoppen og listene (I dag, Gjøremål, Husarbeid, Senere i dag, I morgen, Senere, Gjort i dag, prosjekter med antall), oppgavene i midten med kilde og frist på radene og 5 flere før «Vis 5 til», oppgaven til høyre. Dra en oppgave til en liste i sidepanelet: I morgen/Senere utsetter, I dag/Gjøremål henter tilbake, Gjort huker av, et prosjekt flytter den. Tre kolonner bryter «partall kolonner»-regelen, men er bestilt av Tor. Nettsiden har det samme i et bredt vindu (≥ 1100 px).

## Mac (Tor 2.12.2026)
Mac-appen (`gjoreliste-mac/`) har samme designspråk tilpasset Mac: tre kolonner som Påminnelser (poengtoppen uendret og listene i sidepanelet | oppgavene | oppgaven), viktighet som «+poeng»-pille til høyre, høyreklikk-meny, sveip på styreflaten (venstre stryker, høyre i morgen), husarbeid-kjedene i verktøylinja, angre-boble nederst, menyer og hurtigtaster, innstillinger i ⌘,. Nye funksjoner på iPhone og nettsiden skal også inn på Mac.
