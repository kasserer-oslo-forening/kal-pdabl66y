# Møter for Mac

Mac-utgaven av Møter (sakspapirer). Den bruker **all koden** fra iPhone-appen (`mote-ios/Mote`) unntatt
`MoteApp.swift` og ikonet, så de to appene har alltid de samme funksjonene. Det eneste Mac-egne ligger i
`mote-mac/MoteMac/MoteMacApp.swift` (vindu, menylinje, hurtigtaster og Innstillinger).

- Samme data som telefonen (Supabase-prosjektet `gjoreliste`, tabellene `mote_*`): standpunkt, notater, nye
  dokumenter og møter synkes med en gang. Appen henter nytt hvert 2. minutt og når den blir aktiv.
- Sidepanel med Møter, Ta stilling, Spør og Søk. Møter har møtelista og møtet ved siden av hverandre.
- Hurtigtaster: ⌘N nytt møte, ⌘R oppdater, ⌘1–3 Møter / Ta stilling / Spør, ⇧⌘F søk, ⌘, innstillinger.
- Dra PDF/Word-filer inn i et møte, eller slipp dem på Dock-ikonet – Claude leser dem inn.
- Dokumenter åpnes i Kvikkvisning.

Bundle-ID er den samme som iPhone-appen (`no.sparhell.mote`), så Mac-utgaven er samme app i App Store Connect.
**Tor må legge til plattformen macOS på Møter i App Store Connect før første opplasting går gjennom.**

Bygges av `.github/workflows/mote-mac.yml` når noe i `mote-mac/` eller `mote-ios/Mote/` endres.

## Når du endrer iPhone-appen
Koden er felles. Bruk `.oppe` / `.nede` (i `Plattform.swift`) i stedet for `.topBarTrailing` / `.bottomBar`,
`.innebygdTittel()` i stedet for `navigationBarTitleDisplayMode(.inline)`, og legg ting som bare finnes på
iPhone (tastaturlinja, haptikk-spesifikt osv.) i `#if os(iOS)`.
