# Almanakk for Mac

Mac-utgaven av Almanakk (Tor 2.12.2026). Den deler kalender-, konto-, vær-, synk- og tolkekoden med iPhone-appen
(`almanakk-ios/Almanakk/Models`, `Services`, `Theme.swift`, `Support.swift`, `Krasjrapport.swift`), mens skjermene er egne Mac-skjermer i `AlmanakkMac/`.
Bundle-ID er den samme som iPhone-appen (`no.sparhell.almanakk`), så Mac-utgaven er samme app i App Store Connect (Tor har lagt til plattformen macOS).
Bygges av `.github/workflows/almanakk-mac.yml` og sendes til TestFlight.

## Hva den kan (0.9)
- **Dag, uke og måned** (⌘1/⌘2/⌘3), bla med ⌘← / ⌘→, ⌘T for i dag. Knip på styreflaten bytter visning.
- **Måned** med bånd for heldags, flerdags og nattevakter (samme regel som på iPhone), prikk + tid for resten, vær fra Yr, ukenummer.
- **Dag/uke** med timer, heldagsbånd øverst, overlappende hendelser side om side og rød strek for nå.
- **Dra og slipp**: dra en hendelse til en annen dag (måned) eller tid (dag/uke, kvarter). Har den deltakere, spør Almanakk om oppdatering skal sendes. Gjentakende: bare denne forekomsten.
- **Dobbeltklikk** på tom plass lager ny hendelse der; på en hendelse åpner skjemaet.
- **Hurtigvindu (⌘N)** med norsk fritekst, som i Fantastical: «Styremøte fredag kl 18–20 på Folkets hus /jobb», «Lunsj med Per i morgen 12:30 i 1 time», «Natt 22–06», «Ferie 3.7–17.7», «Kino i kveld». Retur legger den rett inn; «Flere valg …» åpner skjemaet. ⇧⌘N går rett til skjemaet.
- **Panel til høyre** (⌥⌘I): valgt hendelse med alt (sted åpner Kart, «Bli med i møtet» for Meet/Zoom/Teams/Webex, deltakere med svar, klikkbare lenker i notater, forrige/neste hendelse), ellers dagens hendelser.
- **Skjema** som på iPhone: tittel, sted, heldags, start/slutt med varighet, gjentakelse (også egne ukedager), kalender, deltakere med forslag, notater. Spør om serie og om invitasjon skal sendes.
- **Høyreklikk**: Rediger, Dupliser, Flytt til i morgen, Kopier, Slett. ⌘E rediger, ⌘⌫ slett.
- **Søk (⌘F)** i tittel, sted, notater og deltakere, fem år tilbake og to år fram.
- **Sidemeny**: minikalender, kalendersett, kalenderne per konto med avkryssing (endrer settet som vises).
- **Menylinja**: kalenderikon med fritekstfelt og de neste sju dagene.
- **Innstillinger (⌘,)**: Google-kontoer, standardkalender og kalendersett, utseende, bursdager, varsler, vær og synk.
- Henter på nytt hvert 5. minutt og når appen kommer fram (⌘R for nå). Fungerer uten nett (kø som på iPhone).

## Synk med iPhone
Hendelsene synkes alltid gjennom Google. Kalendersett, standardkalender, vær, varsler og «Skjul bursdager» synkes via
Supabase-tabellen `almanakk_oppsett` (én rad, RLS `owner_all`). Logg inn under Innstillinger → Synk med samme e-post og
passord som i Gjøreliste – én gang på Mac og én gang på iPhone (Innstillinger → Synk med Mac).
Kalendernøklene lagres som «e-post|kalender-id», siden konto-ID-ene er forskjellige på hver enhet.

Google-kontoene logges inn på Macen for seg (innloggingen ligger bare i nøkkelringen).
