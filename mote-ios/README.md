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

## Før første bygg kommer i TestFlight
Lag appen i App Store Connect med bundle-ID **`no.sparhell.mote`** (navn f.eks. «Møter – Tor»). Første bygg feiler på opplastingen til det er gjort; kjør så workflowen på nytt.
