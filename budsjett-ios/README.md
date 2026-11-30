# Budsjett – Tors budsjettapp for iPhone

En egen app som virker som You Need A Budget (YNAB), men henter transaksjonene rett fra norske banker via Enable Banking (PSD2, bare lesing). Bygges av GitHub Actions (`budsjett-ios.yml`) og sendes til TestFlight når noe i denne mappa endres på `main`.

## Slik virker den
- **Budsjett:** «Klar til fordeling» øverst. Fordel pengene ut på kategoriene til det står 0 kr. Mål per kategori (fast beløp i måneden, spar opp innen en dato, hold en saldo). Sveip for å fylle et mål eller dekke overforbruk. Tilgjengelig beløp ruller over til neste måned.
- **Kredittkort som i YNAB:** kortkjøp fra en kategori med dekning flytter pengene til kortets betalingskategori. Kjøp uten dekning blir oransje (ny gjeld). Kontant-overforbruk trekkes fra «Klar til fordeling» neste måned.
- **Kontoer:** saldo, avstemming mot banken, søk, sveip for å godkjenne. «Til gjennomgang» samler nye transaksjoner som trenger kategori.
- **Automatisk kategori:** regler (slå på «Bruk alltid for …») og ellers samme kategori som sist for samme mottaker. Overføringer mellom egne kontoer kobles automatisk.
- **Plan:** snitt per måned, gjeld med nedbetalingsplan og graf, langtidsmål.
- **Forslag fra Claude:** alle transaksjoner fra banken får en foreslått kategori, alternativer og en undergruppe (f.eks. «Mat ute og kafé»). De ligger under «Til gjennomgang», gruppert, så hele grupper kan godtas med ett trykk. Reglene ligger i `budsjett.forslagsregler` og brukes av `budsjett.foresla()`.
- **Diverse med undergrupper:** Kategoriene følger Tors oppsett (Faste kostnader, Variable kostnader, Sparemål). Det som ikke passer, havner i Diverse med en undergruppe. Under Diverse → «Undergrupper» kan en undergruppe gjøres til egen kategori (`budsjett.skill_ut`).
- **Fersk start:** budsjettet regnes fra `budsjett.innstillinger` → `budsjett_start` (1.11.2026). Eldre historikk brukes bare til snitt og plan.
- **Pengealder** (YNABs regel 4).

## Data og sikkerhet
- Alt ligger i Supabase-prosjektet `gjoreliste`, i det **private skjemaet `budsjett`**. Det er ikke åpent for PostgREST eller anon-nøkkelen.
- Appen snakker bare med Edge-funksjonen `budsjett` (kildekoden ligger i `supabase/index.ts`). Funksjonen sjekker Tors vanlige Supabase-innlogging mot lista `eiere` i `budsjett.innstillinger`.
- Enable Banking-nøklene ligger som Edge-hemmeligheter (`EB_APP_ID`, `EB_PRIVATE_KEY`), aldri i repoet.
- Synk: pg_cron-jobben `budsjett-banksynk` kaller funksjonen kl. 05:50, 13:50 og 19:50 (norsk vintertid) med en nøkkel fra Vault (`budsjett_app_token`).
- Beregningen ligger i databasen: `budsjett.oversikt(måned)`, `budsjett.beregn(måned)`, `budsjett.klar_til_fordeling(måned)`, `budsjett.pengealder()`, `budsjett.autokategoriser()`, `budsjett.foresla()`, `budsjett.skill_ut()`. Claude kan bruke dem direkte med SQL.

## Bank
Tor registrerer en app hos Enable Banking (produksjon, «Activate by linking accounts») med redirect-URL
`https://oqdjxiokzjepznvhbvkn.supabase.co/functions/v1/budsjett/callback`. Banker kobles fra appen (Kontoer → + → Koble til bank) med BankID. Samtykket må fornyes omtrent hvert halvår (Innstillinger → sveip på banken → Forny).

Bundle-ID: `no.sparhell.budsjett`. URL-skjema: `budsjett://`.

## Uten nett og samtykkevarsel (0.2)
- Alt appen leser (oversikt, kategorier, transaksjoner, plan, historikk, regler, undergrupper) lagres på telefonen og vises uten nett. I tillegg hentes de siste 12 månedene (oversikt og alle transaksjoner) i bakgrunnen, høyst hver 6. time. Uten nett filtreres de lagrede transaksjonene på samme måte som i funksjonen.
- Lageret ligger i Application Support (`budsjett-mellomlager/`), utenfor iCloud-sikkerhetskopien, med filbeskyttelse «complete unless open». Det slettes når du logger ut.
- Raden «Uten nett – tallene er fra …» vises øverst i budsjettet når tallene kommer fra telefonen.
- **Samtykket hos Enable Banking:** appen varsler 14 og 3 dager før det går ut, og samme dag kl. 10, med beskjed om å fornye (Innstillinger → sveip på banken → Forny).
- Tilgang: eierlista i `budsjett.innstillinger` har bare kontoen som finnes (30.11.2026), og skjemaet `budsjett` er stengt for API-et.

## Endringer uten nett regnes ut lokalt (0.3)
- Fordeling, flytting, kategorisering og godkjenning uten nett legges i en kø (`budsjett-ko.json`) og regnes ut med en gang på telefonen: kategoriens fordelt/tilgjengelig, «Klar til fordeling», ukategorisert og ikke godkjent, og transaksjonslistene.
- Når nettet er tilbake, sendes køen i rekkefølge, og tallene hentes på nytt fra databasen, som regner nøyaktig (for eksempel kredittkort og pengealder, som ikke regnes lokalt).
- Ny transaksjon, sletting og autofordeling uten nett legges også i køen, men tallene oppdateres først når nettet er tilbake.
