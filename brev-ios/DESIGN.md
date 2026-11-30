# Design – Brev

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** blå, mørk Spark-grå bakgrunn (Tors valg – beholdes).

## Vedtatt (Tor 30.11.2026)
- **Ny e-post nederst i søylen**, der tommelen hviler.
- Innboks-menyen som tittel med `toolbarTitleMenu`, ikke egen tekstmeny i verktøylinja.
- Søkefeltet ligger i innholdet under tittelen (som Filer på Duo), ikke i verktøylinja.
- Innstillinger flyttes ut av verktøylinja (inn i postkasselista).
- Søkefeltets bredde skal ikke regnes ut fra `UIScreen.main`.
- Sveipet (DirectSwipe) beholdes, men skal ha VoiceOver-handlinger og respektere «Reduser bevegelse».
- Lyd når e-posten faktisk er sendt (følger lydbryteren).
- Indre skjerm: liste og e-post side om side, som Mail.
