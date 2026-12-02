# Hjem – iPhone og iPad

Native SwiftUI-app for hjem-huben. Samme data som nettsiden `hjem/` (Supabase-tabellene `hjem_liste`, `hjem_beskjed`, `hjem_innstillinger`).

- Bundle-ID: `no.sparhell.hjem` · Workflow: `hjem-ios.yml` · Universell (iPhone + iPad)
- iPhone: én liste (vær, husk i dag, beskjeder, handle-/huskeliste)
- iPad: tre kolonner med stor klokke. «Veggskjerm» i Innstillinger holder skjermen på
- Beskjeder tegnes med PencilKit (Apple Pencil eller finger) og lagres i det felles strekformatet, så Android og nettsiden kan vise dem
- Været fra MET Norway, posisjonen lagres én gang i `hjem_innstillinger` (`sted`)
- Henter nytt hvert 20. sekund mens appen er åpen

Appen er laget i App Store Connect under navnet «bumhjem» (29.11.2026). På hjemskjermen heter den «Hjem».

## Uten nett (0.2)
- Siste lister, beskjeder og posisjon lagres på enheten (`hjem-cache.json`) og vises med en gang appen åpnes.
- Nye ting, avkrysninger, sletting og beskjeder lagres først på enheten og legges i en kø som sendes når nettet er tilbake (hver gang appen henter, hvert 20. sekund).
- Feiler hentingen, vises raden «Uten nett» / «Får ikke kontakt» øverst med hvor gamle dataene er og hvor mange endringer som venter.

## Veggskjerm på iPad (30.11.2026)
iPaden viser store fliser: klokke, vær, husk i dag, siste beskjed, kalender (i dag og i morgen) og handleliste. Kalenderen hentes fra kalenderne som er lagt inn på iPaden selv (Innstillinger → Kalender → Kontoer). Første gang spør appen om tilgang til kalenderen.

## Varsler (0.3, 2.12.2026)
- Innstillinger → Varsler → «Nye beskjeder og ting på listene» (på som standard på iPhone, av på iPad/veggskjerm).
- Telefonen lagrer push-tokenet og hvem som bruker den i `hjem_push_enheter`. Triggerne `hjem_push_beskjed` og `hjem_push_liste` kaller Edge-funksjonen `hjem-push` (kode i `supabase/functions/hjem-push/`), som sender med APNs (samme nøkler som Brev).
- Beskjeder varsles til den de er til (eller alle andre enn avsenderen når de er til «Alle»). Listeting varsles til alle andre enn den som la dem til. Ingen banner mens appen er åpen.
