# Design – Jobb

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** oransje.

## Vedtatt (Tor 30.11.2026)
- **Fanene skal være systemets `TabView` med `.sidebarAdaptable`.** Søylen til høyre på Duo kommer fra systemet. Lag aldri egen fanelinje eller meny. Designsjekken stopper bygget hvis `TabView` forsvinner.
- Ytre skjerm: «I dag», TOPAS, FIDO, Lok + søk. De andre sidene i meny/sidepanel.
- Indre skjerm: alle sidene i sidepanelet.
- «I dag» viser neste dagsverk, avvik og hvem som er på jobb.
- Tor er usikker på om «I dag» dekker det han trenger. Spør Tor hva han trenger før forsiden bygges videre ut.
