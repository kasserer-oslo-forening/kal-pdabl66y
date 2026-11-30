# Design – Gjøreliste

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** grønn (`accent`, mørk skogsgrønn). **Nettsiden `gjoreliste/` skal alltid være lik appen** i funksjon og design.

## Hva appen er for (Tor 30.11.2026)
- Gjøreliste skal være **leken og gamified**. Hovedpoenget er at Tor ser hvor mye han har fått gjort, og at **det store tallet går opp**. Det motiverer ham.
- Den skal være **hyggelig å åpne, ikke stressende**. Ingen store røde tall, ingen skremmende lister over alt som ikke er gjort.

## Vedtatt
- **Toppen (Tor 30.11 kl. 22:48):** Variant **A «Poengtavla»** er standard: hilsen, stort poengtall, «+N» som spretter opp ved avkryssing, tykk fremdriftsstripe, brikker for streak, antall gjort og rekord. Variant **B «Dagens strekning»** (tog som kjører mot dagsmålet, stasjon hver 25. poeng) skal kunne velges i Innstillinger. Når dagsmålet nås, blir toppen grønn med konfetti i begge variantene («alt etter målet er bonus»). Utkastene ligger i design-rapporten. Ikke gjør toppen mindre, og ikke slå den sammen med tittelen.
- Poeng per oppgave vises som «+25» i en rolig grønn kapsel, og den viktigste har fylt kapsel (forslag, ikke godkjent ennå).
- Viktighet vises som et lite, rolig tall i myk kapsel. Ingen rødt eller oransje. 5 og 4 i appens grønne, 3 og lavere grått (Tor 30.11 kl. 19:41).
- Gjøremål og husarbeid kan vises i hver sin liste eller samlet (innstilling `tody_samlet`). **Standard er hver sin seksjon på samme skjerm**: gjøremålene først, så husarbeid fra Tody under. Husarbeid må aldri fortrenge viktige gjøremål som e-poster som skal besvares. Husarbeid gir poeng til det store tallet.
- Husarbeid-knappene (oppvask, klesvask, søppel) ligger i verktøylinja og havner i søylen på Duo. De skal være SF Symbols med systemets `.badge()`, ikke bilder tegnet med `UIGraphicsImageRenderer`.
- «Ny oppgave» er uthevet nederst i søylen.
- Å huke av: sirkelen fylles med farge og gir suksesshaptikk, raden blir stående ca. ett sekund, så klapper den sammen. Angre i 6 sekunder.
- Indre skjerm: sidepanel med lister (I dag, Husarbeid, Venter på, Senere, prosjekter), som Påminnelser.

## Ikke gjør
- Ikke vis rødt, «forsinket i X dager» eller andre ting som lager dårlig samvittighet.
- Ikke fjern poengtallet eller gjør det mindre fremtredende uten Tors OK.
