# Møter (iOS)

Tors app for sakspapirer og møteforberedelse. Bundle-ID `no.sparhell.mote`, workflow `mote-ios.yml` (TestFlight).

## Slik virker det
- **Data:** Supabase-prosjektet `gjoreliste`, tabellene `mote_moter`, `mote_saker`, `mote_dokumenter`, `mote_samtaler` (RLS `owner_all`). Originalene ligger i Storage-bøtta `mote` (privat).
- **KI:** Edge-funksjonen `mote` (kode i `supabase/functions/mote/index.ts`, Claude Sonnet via `ANTHROPIC_API_KEY`):
  - `tolk` – leser et dokument (PDF/Word/tekst), finner møtet og sakene, og fører inn nye saker, tillegg og endringer.
  - `oppsummer` – sammendrag av møtet og hver sak.
  - `spor` – svar ut fra saken/møtet og fulltekstsøk i hele historikken.
  - `last-opp` – for Claude-kjøringene: `select public.mote_send('last-opp', jsonb_build_object('filnavn', …, 'mime', …, 'base64', …, 'kilde', …, 'avsender', …, 'mottatt', …))`.
- **Søk:** RPC `mote_sok(q)` (norsk fulltekst).
- **Nye sakspapirer** kommer inn på tre måter: «Del» → «Møter» på telefonen, «Legg til dokument» i et møte, og den daglige innboks-kjøringen (regel i `config` → `instruks-innboks`).

## App Store Connect
Appen er laget i App Store Connect (1.12.2026) med bundle-ID `no.sparhell.mote`. Workflowen registrerer bundle-ID-en selv hvis den mangler (navnet «Moter» uten ø – Apple godtar bare ASCII).

## Uten nett (0.4, 2.12.2026)
- Møtene, sakene og dokumentlisten lagres på enheten (`mote-lager.json` i Application Support) og vises med en gang, også uten dekning. Raden «Uten nett – viser det som er lagret …» står nederst i møtelista når serveren ikke svarer.
- Originalene til møter de neste 14 dagene lastes ned i bakgrunnen hver gang møtene hentes, og ligger i `mote-filer/` (ikke i iCloud-sikkerhetskopien). Åpnede originaler lagres også der, ikke lenger i tmp.
- Originaler til møter som var for mer enn 60 dager siden, slettes fra enheten (de ligger fortsatt på serveren).
- Gjelder både iPhone og Mac (delt `Store.swift`).
