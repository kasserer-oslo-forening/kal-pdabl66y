# Referat for iPhone (tidligere Møtelogg)

Tar opp møter (også med låst skjerm), transkriberer med Gemini omtrent hvert 20. sekund, oppsummerer og lagrer møtene på telefonen.

## Bygg i skyen og installer via TestFlight (anbefalt)

`.github/workflows/referat-ios.yml` bygger appen og sender den til TestFlight hver gang noe i `motelogg-ios/` endres på `main`. Den bruker de samme hemmelighetene som Gjøreliste (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID`). Appen heter Referat i App Store Connect, med bundle-ID `no.sparhell.motelogg` (widget: `no.sparhell.motelogg.widget`) – samme ID som den gamle Møtelogg-appen, så TestFlight-versjonen erstatter den på telefonen. Installer den fra TestFlight-appen på iPhonen.

## Slik bygger du appen på Mac (gammel måte, gratis Apple-ID)

1. **Hent filene:** Last ned dette repoet som ZIP (grønn «Code»-knapp → Download ZIP) og pakk det ut.
2. **Lag prosjektet:** Åpne Xcode → *File → New → Project* → **iOS → App**.
   - Product Name: `Motelogg`
   - Interface: **SwiftUI**, Language: **Swift**, Storage: **None**
3. **Bytt ut filene:** Slett `ContentView.swift` og `MoteloggApp.swift` som Xcode lagde (*Move to Trash*).
   Dra inn de tre filene fra `motelogg-ios/Motelogg/` i prosjektet (huk av *Copy items if needed*).
4. **Mikrofontillatelse:** Klikk på prosjektet → target **Motelogg** → fanen **Info** → `+` →
   *Privacy - Microphone Usage Description* = `Møtelogg tar opp møter for å transkribere dem.`
5. **Opptak med låst skjerm:** Fanen **Signing & Capabilities** → `+ Capability` → **Background Modes** → huk av **Audio, AirPlay, and Picture in Picture**.
6. **Signering:** Samme fane → *Team* → velg Apple-ID-en din (*Personal Team*).
   Sett **Minimum Deployments** til iOS 17 eller nyere (fanen *General*).
7. **Installer:** Koble iPhonen til med kabel, velg den øverst i Xcode og trykk ▶︎ (Run).
   - Første gang: på iPhonen, slå på *Innstillinger → Personvern og sikkerhet → Utviklermodus*.
   - Stol på utvikleren: *Innstillinger → Generelt → VPN og enhetsadministrasjon* → Apple-ID-en din → *Stol på*.
8. Åpne appen → tannhjulet → lim inn Gemini API-nøkkelen.

Med gratis Apple-ID må appen installeres på nytt fra Xcode hver 7. dag. Møtene beholdes.

## Lyden går aldri tapt (1.1)
- Hver bit (standard 60 sek.) lagres i Application Support (`referat-lyd/<opptak>/`), ikke i `tmp`, og køen ligger på disk (`referat-ko.json`).
- Uten nett eller hvis Gemini ikke svarer, blir bitene liggende og prøves på nytt med økende pause (opptil 5 minutter), når nettet kommer tilbake og når appen åpnes. Lukkes appen, fortsetter køen neste gang den åpnes. Teksten havner i riktig opptak selv om du har gått videre.
- Feil som ikke skyldes nett (f.eks. nøkkelen mangler) stopper ikke opptaket: biten merkes, lyden beholdes, og den prøves igjen når nøkkelen legges inn eller etter 10 minutter.
- Lyden beholdes i 30 dager etter at den er transkribert. «Transkriber på nytt» i et lagret opptak sender hele lyden til Gemini igjen.
- Gemini-nøkkelen ligger nå i nøkkelringen på telefonen (flyttes automatisk fra de gamle innstillingene). Den deles fortsatt via `referat_settings` når du er logget inn.

## Transkripsjon i bakgrunnen (1.2)
- Opptaket går alltid i bakgrunnen og med låst skjerm (lydmodus), og teksten kommer underveis.
- Når opptaket er stoppet og appen legges ned eller lukkes, gjør iOS ferdig transkripsjonen med en bakgrunnsjobb (`BGProcessingTask`, `no.sparhell.motelogg.transkriber`) så snart det er nett. Appen ber også om litt ekstra tid rett etter at den legges ned.
- iOS bestemmer selv når bakgrunnsjobben kjører (oftest innen noen minutter når telefonen har nett). Åpner du appen, fortsetter det med en gang.

## Avspilling, pause og mindre lyd (1.3, 2.12.2026)
- **Lyden tas opp som AAC** (16 kHz mono, 32 kbit/s), ca. 14 MB i timen. Et konferansedøgn på 8 timer tar rundt 115 MB, mot 920 MB med WAV før. Virker ikke AAC på telefonen, brukes WAV som før. Tar Gemini ikke imot AAC, gjøres biten om til WAV på telefonen og sendes på nytt.
- **Behold lyden:** Innstillinger → Opptak: 30 dager, 90 dager (standard), 1 år eller alltid. Der står også hvor mye plass lyden tar. Lyd som ikke er transkribert, slettes aldri.
- **Avspilling:** i et lagret opptak (og i opptaksskjermen når opptaket er stoppet): spill/pause, 15 sek. tilbake/fram, fart (1×–2×) og glidebryter. Trykk på tidsmerket ved teksten for å høre det stedet. Minuttet som spilles, er markert. Spiller videre i bakgrunnen og kan styres fra låseskjermen. Lyden finnes bare på telefonen som tok opptaket.
- **Pause:** knappen der Start sto. Biten som tas opp, sendes til transkripsjon, klokka står stille, og Live Activity forsvinner til du trykker Fortsett. Tidsmerkene hopper over pausen, så avspillingen stemmer med teksten.
