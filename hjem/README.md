# Hjem – hjem-huben

Nettversjonen av hjem-huben. Tor bruker de native appene (`hjem-ios/`, `hjem-android/`); nettsiden beholdes for Elisabeth, som trolig vil teste på telefonen via nettsiden først.
Adresse: https://torsparhell.github.io/kal-pdabl66y/hjem/

## Versjon 1 (29.11.2026)
- Klokke og dato
- Været nå og resten av dagen fra MET Norway (yr), time for time
- «Husk i dag»: huskeliste-ting med frist i dag eller tidligere, det som står på handlelista og nye beskjeder
- Felles handleliste og huskeliste (huskelista har frist: i dag, i morgen eller dato)
- Beskjeder med tekst og/eller tegning (finger eller Apple Pencil, trykkfølsom), merkes «Sett» når mottakeren har åpnet dem
- Alt oppdateres live mellom enhetene (Supabase Realtime)

## Visninger (Innstillinger → Visning, eller `?modus=` i adressen)
- `auto` – telefon/nettbrett
- `vegg` – veggskjerm: større skrift, tre kolonner, holder skjermen våken
- `eink` – svart-hvitt uten animasjoner

Innstillingene «Hvem bruker den» og «Visning» lagres per enhet.

## Data (Supabase `gjoreliste`)
- `hjem_liste` – handle- og huskeliste
- `hjem_beskjed` – beskjeder; `tegning` er JSON med streker i koordinater 0–1
- `hjem_innstillinger` – felles innstillinger, f.eks. `sted` (lat/lon for været)

RLS `owner_all` (`is_owner()`). `hjem_liste` og `hjem_beskjed` logges i `endringslogg`.
Elisabeth må legges inn i `is_owner()` før hun kan logge inn med egen konto.

## Neste versjoner
2. Sparemål (fra budsjett-skjemaet) og værmål («plante ute») med estimert dato
3. Bilder fra favorittalbum, musikk via Home Assistant (Nabu Casa), e-ink-finpuss
