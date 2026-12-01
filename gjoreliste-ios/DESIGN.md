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

## Bestilt av Tor 1.12.2026 – ikke bygget ennå (Gjøreliste-chatten gjør det)
**Den indre skjermen skal gi mer enn en bredere liste.** Tor: «Det er bare en lang versjon av den som finnes, den ser klønete ut, og jeg får for lite igjen for å brette ut – ikke mer informasjon og ikke mer funksjonalitet.» I dag viser den bred skjerm én lang liste og oppgaven i et panel til høyre.
Forslag (følg designreglene; avvik spørres om først):
1. **Tre kolonner som Påminnelser:** sidepanel til venstre med listene (Gjøremål, Husarbeid, Senere i dag, Venter på, prosjekter med antall), oppgavelista i midten, oppgaven til høyre (finnes).
2. **Poengtoppen** (A/B) øverst i sidepanelet, så midten bare er oppgaver. Den skal fortsatt være stor og leken.
3. **Mer informasjon per rad** når det er plass: kilde (e-post, Signal …), frist og bonuspoeng på samme linje. Flere oppgaver synlige før «Vis 5 til».
4. **Mer funksjonalitet:** dra oppgaver mellom lister og til «I morgen», se husarbeid og gjøremål side om side, og dagens historikk (hva du har gjort i dag) i sidepanelet.
5. Den ytre skjermen skal ikke endres. **Nettsiden skal få det samme** i et bredt vindu (regel: appen og nettsiden er like).
6. Før endringene i `design/ENDRINGSLOGG.md`.
