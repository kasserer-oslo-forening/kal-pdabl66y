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

## Brief før jobb (fra versjon med Briefing.swift)
- **Tog-fanen** viser toget du kjører nå, ellers det neste. Det forrige toget vises bare hvis det er mer enn 24 timer til det neste.
- **Lok:** først sjekkes lokparkering, der hvert lokkort viser toget det er satt opp til (for eksempel «5811-20:36»). Kort som står på et spor (R52–R55) er lok som er der. Kort til høyre for sporene er planlagt parkert der, men har ikke kommet ennå. Da hentes posisjonen fra GTPS («Ikke på Alnabru ennå (planlagt R54) · nå nær Tretten»). Vendingslista (håndskrevne numre via Apple Vision) brukes som kontroll. Svaret vises på Dagsverk og Tog med Kart-knapp. Finner appen ikke loket, står det hvorfor.
- **Vognopptak og ATC:** når vognopptaket for toget ligger på SharePoint, viser Tog lengde, vekt, bremseprosent, bremsegruppe og største hastighet, og regner ut ATC-verdiene (sth, lengde, T, R) fra ATC-tabellen rev. 13.1 (C-70-GEN-0001). Hele tabellen ligger bak «ATC-tabell». Appen ser etter vognopptaket hvert 10. minutt.
- **FIDO og GTPS** åpner på neste tog/lok når appen kommer fram etter mer enn 30 minutter, med mindre du selv har gått et annet sted.
- **Sirkulærer:** et oransje banner på Dagsverk og Tog når du har sirkulærer som må kvitteres. Banneret åpner Ordrekontroll i TOPAS, der du leser og kvitterer selv.
- **TPO:** ramme vises med navn og tid. Ledige tjenester hentes 31 dager fram og vises i en kalender sammen med dagsverkene dine og private avtaler fra Almanakk. Almanakk deler dem gjennom den delte nøkkelringen `58JTXHRBED.no.sparhell.almanakk.shared`, se `Jobb.entitlements` og steget i workflowen. Kalenderen viser om en tjeneste passer, krasjer eller gir under 11 timer hvile.

## Kollegaer og Kontakter
- **I Dagsverk** står kollegaene som infolinjer ved riktig tog, for eksempel «Du tar over fra …» før toget og «… tar over etter deg på Alnabru» etter. Trykk på navnet for å ringe. Nummeret kommer fra telefonlista.
- **Kontakter:** *Mer → Synk kolleger til Kontakter* legger alle i telefonlista inn i Kontakter som «Fornavn CN Etternavn» (firma CargoNet, stilling «Lokfører, depot», gruppe «CargoNet»). Første gang spør iOS om tilgang. Etter det synkes det av seg selv hver gang telefonlista hentes på nytt.
  - Kontakter du har lagret selv med samme nummer, endres ikke.
  - Ingen kontakter slettes.

## Alarm før jobb
- Når det er under 24 timer til neste oppmøte, viser Dagsverk et oransje banner, for eksempel «Sett alarmer kl. 21:15 og 21:20». Trykker du, spør appen om du vil ha alarmene **1 t eller 2 t før** oppmøtet. Ved nattevakt (oppmøte 20:00–03:59) er 2 t før foreslått først, ellers 1 t.
- **Det settes alltid to alarmer** med AlarmKit. De ringer som Klokke-alarmen, også i stille modus:
  1. **Alarm 1** bruker den dempede lyden `jobbalarm.wav`. Det er en egen lydfil på 28 sekunder, spilt inn svakere (topp på ca. 19 % av full styrke). Den spilles i forhold til alarmvolumet på telefonen. Står telefonen på 10 %, blir den altså enda svakere.
  2. **Alarm 2** går 5 minutter etter med systemets vanlige alarmlyd på telefonens alarmvolum. Den er reserven hvis alarm 1 ikke vekker deg eller lydfila ikke virker.
- Å stoppe alarm 1 stopper ikke alarm 2.
- Står alarmene, vises en grønn boks med begge tidene i stedet for banneret. Setter du nye, fjernes de gamle fra appen først.
- **Alarmene vises ikke i Klokke-appen.** iOS viser ikke alarmer fra andre apper der. Se dem under *Mer → Alarmer*, eller trykk på den grønne boksen. Lista viser det iOS har registrert for Jobb akkurat nå. Sveip for å slette.
- **Prøv alarmene** i samme liste: ringer om 1 min med dempet lyd og om 2 min med vanlig lyd, uten å røre alarmene før jobb.
- Appen ser bare alarmer den har satt selv. Alarmer i Klokke-appen kan ikke leses av andre apper.
