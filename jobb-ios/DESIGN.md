# Design – Jobb

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** oransje.

## Vedtatt (Tor 30.11.2026)
- **Fanene skal være systemets `TabView` med `.sidebarAdaptable`.** Søylen til høyre på Duo kommer fra systemet. Lag aldri egen fanelinje eller meny. Designsjekken stopper bygget hvis `TabView` forsvinner.
- Ytre skjerm: «I dag», TOPAS, FIDO, Lok + søk. De andre sidene i meny/sidepanel.
- Indre skjerm: alle sidene i sidepanelet.
- «I dag» viser neste dagsverk, avvik og hvem som er på jobb.
- **Forsiden er Dagsverk** (Tor 1.12.2026): den dekker det han trenger, men skal være ryddig. Den er tegnet i `Scripts/topas-skall.js`. Stil: systemfarger, oppgavene i én gruppert liste med tynne skillelinjer (som Påminnelser), pågående oppgave med farget kant til venstre, skjema i lista med oransje markering når det haster, runde knapper. Ikke gå tilbake til separate kort per rad eller stiplede rammer.
