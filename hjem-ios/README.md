# Hjem – iPhone og iPad

Native SwiftUI-app for hjem-huben. Samme data som nettsiden `hjem/` (Supabase-tabellene `hjem_liste`, `hjem_beskjed`, `hjem_innstillinger`).

- Bundle-ID: `no.sparhell.hjem` · Workflow: `hjem-ios.yml` · Universell (iPhone + iPad)
- iPhone: én liste (vær, husk i dag, beskjeder, handle-/huskeliste)
- iPad: tre kolonner med stor klokke. «Veggskjerm» i Innstillinger holder skjermen på
- Beskjeder tegnes med PencilKit (Apple Pencil eller finger) og lagres i det felles strekformatet, så Android og nettsiden kan vise dem
- Været fra MET Norway, posisjonen lagres én gang i `hjem_innstillinger` (`sted`)
- Henter nytt hvert 20. sekund mens appen er åpen

Første gang: Tor må lage appen i App Store Connect med bundle-ID `no.sparhell.hjem` (navn «Hjem»), så kommer byggene i TestFlight.
