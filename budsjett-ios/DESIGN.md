# Design – Budsjett

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** systemets blå, grønn for «klar til fordeling».

## Vedtatt (Tor 30.11.2026: «Nydelig»)
- Regnearket med fire kolonner beholdes (viser flest kategorier på den lave skjermen).
- Måneden som tittel med meny (`toolbarTitleMenu`); ingen piler i en egen linje.
- «Klar til fordeling» som grønn linje under tittelen, ikke helgrønt felt.
- Kolonnetitlene er første rad i lista, ikke egen `safeAreaInset`-linje.
- Fordel automatisk uthevet i søylen; innboksen med systemets `.badge()`.
- Fanelinja (Budsjett, Kontoer, Plan) er systemets `TabView`.
- Indre skjerm: kategorien i `.inspector` til høyre i stedet for ark.
