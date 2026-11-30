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
