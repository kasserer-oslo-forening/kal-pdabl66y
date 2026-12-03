# Bygg, TestFlight og byggemaskinen

Flyttet hit fra CLAUDE.md 3.12.2026 (Tor), så chatter som ikke bygger slipper å lese det. **Les denne fila før du pusher noe som bygger, eller når et bygg feiler.**

## Bygg og TestFlight
- Hver app har en workflow som bygger og sender til TestFlight når noe i appens mappe endres på `main`. Den kan også kjøres manuelt (Actions → Run workflow).
- **Byggemaskin:** Hver Apple-workflow starter med jobben `velg-maskin` (på `ubuntu-latest`), som kjører `.github/scripts/velg-maskin.py`: bygget går dit det blir ferdig først, MacBooken (se under) eller GitHub sin `xcode-27`. Er Macen opptatt, venter jobben (opptil 25 min) så lenge «ventetid + byggetid på Macen» er kortere enn «kø + byggetid på GitHub», ut fra målte byggetider per workflow. Apple krever iOS 27 SDK fra april 2027, og `macos-26` har bare Xcode 26.6.
- **Xcode-versjon (Tor 2.12.2026):** Xcode 27.1 eller nyere, aldri beta. Steget «Velg Xcode» velger den nyeste ikke-beta Xcode på maskinen som er 27.1 eller høyere (via `DEVELOPER_DIR`, ikke `sudo xcode-select`, så det virker på Macen), skriver valgt Xcode- og SDK-versjon i loggen, og stopper bare hvis ingen slik finnes eller iOS SDK er under 27.1.
- Signering skjer automatisk med App Store Connect-nøkkelen. Hemmelighetene er felles: `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`.
- Byggnummeret settes fra `github.run_number`. Endre `MARKETING_VERSION` ved en ny versjon.
- Legg `ITSAppUsesNonExemptEncryption = NO` i Info.plist (appene bruker bare HTTPS).
- **Ny app:** kopier en eksisterende Apple-workflow (med `velg-maskin`, «Velg Xcode» og mellomlagringen) og bytt navn, `paths`, `concurrency.group`, `PROJECT`, `SCHEME` og mappenavnet i cache-nøkkelen. Første bygg registrerer bundle-ID-en, men opplastingen feiler med «Error Downloading App Information» til Tor har laget appen i App Store Connect med nøyaktig samme bundle-ID. Bekreft bundle-ID-en med Tor før han lager den.
- **Gamle utviklersertifikater ryddes automatisk** (Tor 29.11.2026). Alle Apple-bygg kjører `.github/scripts/rydd-sertifikater.py` før arkivet bygges. Det trekker bare tilbake utviklersertifikater (aldri Distribution), bare når det er 3 eller flere, og lar sertifikater fra den siste timen stå (Tor 1.12.2026, var 2 timer). Nye workflows skal ha samme steg.
- **Følge med på bygg uten token** (repoet er offentlig): `https://api.github.com/repos/torsparhell/kal-pdabl66y/actions/runs?per_page=10`, og `…/actions/jobs/<job-id>/logs` for logger.

## Bygg smartere, og ikke vent på bygget (Tor 1.12.2026, gjelder alle app-chatter)
1. **Mellomlagring:** Apple-workflowene bruker `actions/cache` for Swift-pakker (`~/Library/Caches/org.swift.swiftpm`) og DerivedData (med `SourcePackages`), med nøkkel ut fra appens mappe, `Package.resolved` og Xcode-versjonen. Bare på GitHub-maskiner; Macen beholder DerivedData lokalt. Mellomlagre aldri arkiv, profiler eller signerte filer (`ArchiveIntermediates` er utelatt).
2. **Bygg bare det som er endret:** `paths` dekker bare appens egne mapper, delte mapper den faktisk bruker, og sin egen workflow-fil. `"!**/*.md"` gjør at endringer bare i dokumentasjon ikke bygger, og `design/` er ikke med. Brev: endringer i de delte mappene (`brev-ios/Brev/Models`, `Services`, `Theme.swift`) bygger både iOS og Mac; ellers bygger `brev-ios/` bare iOS og `brev-mac/` bare Mac.
3. **Samtidig, og bare siste push:** iOS og Mac er egne workflows som kjører samtidig. `concurrency` med `cancel-in-progress: true` gjør at et nytt push avbryter et eldre bygg av samme app. Et avbrutt bygg er ikke en feil.
4. **Ikke vent på bygget:** Push og avslutt svaret, så chatten er ledig for Tor. Sett en påminnelse til chatten selv med `send_later` (ca. 12 minutter, 5 når Macen bygger) som sjekker byggstatus via API-et. Feilet det: les feilene, rett, push og sett ny påminnelse. Vent aldri med `sleep`-løkker. Etter tre mislykkede forsøk på samme feil: stopp og si fra til Tor.
   - **Les bare feilutdraget, ikke hele loggen** (Tor 3.12.2026 – sparer kvote): Når et bygg feiler, lager steget «Feilsammendrag» (`.github/scripts/feilsammendrag.py`) én annotasjon per feil med fil og linje. Les dem først: `https://api.github.com/repos/torsparhell/kal-pdabl66y/check-runs/<job-id>/annotations` (job-id fra `…/actions/runs/<run-id>/jobs`, der `steps[].conclusion` også viser hvilket steg som feilet). Hent hele loggen (`…/actions/jobs/<job-id>/logs`) bare når annotasjonene ikke forklarer feilen, og les da bare relevante linjer (f.eks. `grep -n "error"` eller halen), aldri hele loggen inn i chatten.
   - Nye workflows skal ha samme steg: `tee "$RUNNER_TEMP/build.log"` på kompileringen og `Feilsammendrag` med `if: failure()` før «Lagre logger ved feil».
   - Nye ønsker mens et bygg går: begynn med en gang, og ta med flere ønsker i samme push når de kommer tett.
   - Påminnelser sjekker alltid **siste** bygg for appen. Er det ikke ferdig, sett én ny. Aldri flere påminnelser for samme app samtidig: slett den gamle (`delete_trigger`) når du setter en ny etter et nytt push.
   - Si fra til Tor bare når en versjon er i TestFlight eller noe trenger ham, kort, med versjonsnummer.

## Flere chatter i samme repo samtidig (Tor 3.12.2026)
Etter gjennomgang av byggene 3.12.2026: flytting til delt kode brakk Almanakk og Brev iOS mens andre chatter pushet. Samme regler står i chat-instruksen (config `chat`).
1. **Endrer du delt kode** (`felles/` eller filer flere apper bruker): følg med på byggene til *alle* appene endringen berører, ikke bare din egen, og rett selv det som brekker.
2. **Feiler et bygg på grunn av en fil du ikke har endret** (sjekk `git log` for de siste commitene): ikke rett det selv. Det er jobben til chatten som endret fila, så ikke to chatter retter det samme samtidig. Si fra til Tor hvis det ikke er rettet innen ca. 20 minutter.
3. **Store flyttinger til delt kode** gjøres helst når ingen andre chatter jobber med de samme appene. Sjekk `git log` først: har andre chatter pushet til appene de siste ca. 15 minuttene, si fra til Tor før du starter.
4. **Høyst to chatter på samme app om gangen**, så byggene rekker å bli ferdige (hvert push avbryter forrige bygg av appen). Ser du at flere jobber med appen, samle endringene i færre push.
5. **Versjonsnummeret** økes først etter `git pull --rebase`, rett før push, ut fra det som ligger på `main` da – aldri før.

## MacBooken som byggemaskin (fra 2.12.2026)
- Self-hosted runnere **`torsmbp`** og **`torsmbp-2`** (etiketter `self-hosted`, `macOS`, `ARM64`) på Tors M5 MacBook Pro (16 GB), installert som tjenester (starter når Tor logger inn). To bygg kan kjøre samtidig (Tor 2.12.2026); maskinvalget teller alle runnere som heter `torsmbp*`.
- `velg-maskin` spør GitHub-API-et med hemmeligheten `RUNNER_TOKEN` (fine-grained token, «Administration: read» på repoet) om runnerne er `online`/`busy`, og leser køen og tidligere byggetider. Mangler tokenet eller feiler sjekken, brukes GitHub – bygget stopper aldri av den grunn.
- **Sikkerhet (repoet er offentlig):** Workflowene starter bare på `push` og `workflow_dispatch`, aldri på `pull_request` eller `pull_request_target`. Legg aldri inn en jobb som kan kjøre fremmed kode på Macen.
- Rydd ikke DerivedData på Macen mellom bygg; det er det som gjør den rask. Steget «Rydd arkiv og eksport» sletter arkiv og eksport etter hvert bygg.
- Bruk aldri `sudo` i Apple-workflowene (Macen har ikke passordløs sudo).
- **Apper som må signeres lokalt** (Gjøreliste iOS, app-grupper): på Macen lager bygget en midlertidig nøkkelring som standard, Xcode lager et ferskt utviklersertifikat der, og `.github/scripts/mac-signering.py` trekker det tilbake etter bygget (og trekker tilbake gamle «for this machine»-sertifikater uten nøkkel). Standard-nøkkelringen settes tilbake etterpå. `.github/scripts/mac-nokkelring.sh` rydder bort gjenglemte bygg-nøkkelringer før og etter bygget, og en vakt i bakgrunnen setter pålogging tilbake etter en time hvis bygget ble drept før oppryddingen (3.12.2026: en gjenglemt «bygg» fikk Macen til å be Tor om et passord ingen kjenner). De andre appene arkiveres usignert og trenger ingen sertifikater på Macen.
- Sover Macen midt i et bygg, feiler det: kjør det på nytt (går til GitHub hvis Macen er borte).
