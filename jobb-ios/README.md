# Jobb for iPhone

Én app for jobbsidene. Den erstatter Userscripts i Safari, så skriptene trenger ikke ligge lagret på telefonen.

| Fane | Side | Hva appen legger på |
|---|---|---|
| Dagsverk, Tog, Sirkulærer | tog.personell.vy.no | TOPAS-skallet delt i tre faner: dagsverk med kollegaer og telefonnummer; tog med sanntid, trafikk og FIDO-knapp; sirkulærer. Trykker du på et tog i Dagsverk, åpnes det i Tog-fanen |
| FIDO | fido.banenor.no | FIDO-drakten: kompakt rute og kunngjøringer. Appen sender aldri noe og trykker aldri på noe selv |
| SharePoint | nsbas.sharepoint.com (Operativ driftsinformasjon CN) | Mappetre, vognopptak for dine tog og søk |
| TPO | tpowebservice.nsb.no:8512 | Lagret kopi som ikke krever ny innlogging: dine dagsverk 60 dager fram, hvem som er på jobb på stasjoneringsstedet i dag og i morgen (med ramme og lok), ledige tjenester og varsler. Hentes på nytt hver gang du logger inn, siden TPO logger deg ut etter få minutter |
| GTPS | gtps2.cargonet.no | Fullskjermkart som ikke zoomer ut av seg selv, og lok-søk |
| Lok | alnabru.cnlok.org | Lokparkering som mobilliste |

- **Innlogging:** alle fanene deler innlogging, og den huskes mellom gangene. Passord taster du selv. iCloud-nøkkelringen foreslår passordene som i Safari.
- **Lenker mellom sidene** åpnes i riktig fane. Trykker du på «FIDO for 5071» i TOPAS, havner du i FIDO-fanen.
- **Fanene og knappene** ligger i Apples egne beholdere (TabView, NavigationStack og verktøylinje). Derfor flytter iOS dem ut på høyre side på iPhone Duo, mens de ligger nederst og øverst på vanlige iPhoner. Trykker du på fanen du står i, går du til startsiden. Under **Mer** (⋯) finner du åpne i Safari og telefonliste.
- **Telefonlisten** hentes automatisk fra SharePoint én gang i døgnet. Kilden er den nyeste PDF-en «Telefonliste lokpersonale», som leses i SharePoint-fanen der du er innlogget. Navn og numre lagres bare på telefonen, ikke i koden. Under *Mer → Oppdater telefonliste* kan du hente den på nytt.

## Skriptene

Skriptene ligger i `Jobb/Scripts/` og er de samme som Safari-versjonene. Appen legger dem inn selv og sjekker vertsnavnet før hvert skript kjører (se `PageScript.all` i `Sites.swift`). For å endre utseendet på en side endrer du skriptet og bygger på nytt.

## Bygge og installere

**Med betalt Apple Developer Program (anbefalt):** `.github/workflows/jobb-ios.yml` bygger appen og sender den til TestFlight når noe i `jobb-ios/` endres på `main`. Den bruker de samme hemmelighetene som Gjøreliste (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID`). Appen er opprettet i App Store Connect (28.11) med bundle-ID `no.sparhell.jobb`. Installer den fra TestFlight-appen på iPhonen.

**Med gratis Apple-ID (fra Mac):**

1. Åpne `jobb-ios/Jobb.xcodeproj` i Xcode.
2. Velg *Signing & Capabilities* → *Team* → din Apple-ID.
3. Koble til iPhonen, velg den øverst og trykk ▶︎.

Med gratis Apple-ID må appen installeres på nytt hver 7. dag.
