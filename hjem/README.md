# Hjem – nettsiden (fliser)

Nettversjonen av hjem-huben. Bygget som flyttbare fliser, iPad/veggskjerm først. Den native iPad-appen (`hjem-ios/`) og Android-appen (`hjem-android/`) skal få samme flisoppsett.
Adresse: https://torsparhell.github.io/kal-pdabl66y/hjem/

## Fliser
Klokke, Været, Husk i dag, Handleliste, Huskeliste, Beskjeder (tekst og tegning), Gjøremål (fra gjørelista), Sparing (sparekontoene og sparemål), Spart totalt (graf siste år), Julegaver (Elisabeths Google-ark, begge veier), Lys, Støvsuger, Tesla (forvarming), Musikk, Nedtelling, Værmål (f.eks. plante ute) og Bilder (delt iCloud-album).

- «Rediger» eller hold inne en flis: flytt (dra), endre størrelse (⤢), fjern (−), innstillinger (⋯), legg til (+).
- Oppsettet lagres i `hjem_innstillinger` som `fliser-stor` (iPad, PC, vegg) og `fliser-liten` (telefon), og deles mellom enhetene.
- Visning per enhet: Vanlig, Veggskjerm (holder skjermen på) og E-ink.

## Data
- `hjem_liste`, `hjem_beskjed`, `hjem_innstillinger` (bl.a. `sted`, `festede_oppgaver`, `fliser-*`).
- Sparing: RPC `hjem_sparing(uker)` – bare åpne sparekontoer fra budsjett-skjemaet, med ukentlig historikk.
- Gjøremål: `tasks` med prosjekt `hjem` og frist i dag, pluss oppgaver festet i `festede_oppgaver.ids`. Avkrysning setter `done` i gjørelista.
- Edge-funksjonen `hjem` (kode i `supabase/hjem-funksjon.ts`): Home Assistant (`HA_URL`, `HA_TOKEN`), julegavearket via Apps Script (`JULEGAVE_URL`, `JULEGAVE_TOKEN`) og iCloud-album. Nøklene ligger bare i Supabase-secrets.

## Uten nett og sikkerhet (30.11.2026)
- Siden kan åpnes uten nett (`sw.js` lagrer siste versjon av siden). Siste kjente data ligger i nettleseren og vises med «Uten nett – viser det som var oppdatert kl. …».
- supabase-js ligger i `vendor/` med fast versjon og SRI-sjekk, i stedet for å hentes fra jsDelivr.
