# Regler for Claude i dette repoet

Svar alltid på norsk. Eieren er Tor Sparhell. GitHub-kontoen er hans private `torsparhell` (het tidligere `kasserer-oslo-forening`; byttet navn 29.11.2026). Nettsidene ligger på `torsparhell.github.io/kal-pdabl66y/`.

Flere Claude-chatter jobber i dette repoet samtidig, gjerne én per app. Jobb bare i mappene til appen du har fått i oppgave. Endre ikke fellesting (se under) uten at Tor har bedt om det.

## Hva som ligger her
| App | iOS-mappe | Nettside (GitHub Pages) | Workflow | Bundle-ID |
|---|---|---|---|---|
| Gjøreliste | `gjoreliste-ios/` | `gjoreliste/` | `gjoreliste-ios.yml` | `no.sparhell.gjoreliste` (+ `.widgets`) |
| Referat (tidl. Møtelogg) | `motelogg-ios/` | `referat/`, `motelogg/` | `referat-ios.yml` | `no.sparhell.motelogg` (+ `.widget`) |
| Jobb | `jobb-ios/` | – | `jobb-ios.yml` | `no.sparhell.jobb` |
| Almanakk (kalender) | `almanakk-ios/` | – | `almanakk-ios.yml` | `no.sparhell.almanakk` |
| Brev (e-post) | `brev-ios/` | `brev/` | `brev-ios.yml` | `no.sparhell.brev` |
| Budsjett | `budsjett-ios/` | – | `budsjett-ios.yml` | `no.sparhell.budsjett` |
| Hjem (hjem-hub) | `hjem-ios/` | `hjem/` | `hjem-ios.yml` | `no.sparhell.hjem` |
| Møter (sakspapirer) | `mote-ios/` | – | `mote-ios.yml` | `no.sparhell.mote` |

Hjem har også en Android-app i `hjem-android/` (workflow `hjem-android.yml`, APK som GitHub-release `hjem-android`).
Hjem har også en Mac-app i `hjem-mac/` (workflow `hjem-mac.yml`, samme bundle-ID). Den deler `API`, `Models`, `Store`, `Vaer` og `Krasjrapport` i `hjem-ios/Hjem/` med iPhone-appen – hold dem plattformnøytrale (`#if os(iOS)` rundt UIKit og WidgetKit).
Gjøreliste har også en Mac-app i `gjoreliste-mac/` (workflow `gjoreliste-mac.yml`, samme bundle-ID). Den deler `API`, `Ko`, `Score`, `Store`, `Krasjrapport` og `Shared/` med iPhone-appen – hold dem plattformnøytrale (`Haptikk` i stedet for UIKit-kall).
Jobb har også en Android-app i `jobb-android/` (workflow `jobb-android.yml`, APK som GitHub-release `jobb-android`). Den bruker skriptene i `jobb-ios/Jobb/Scripts` direkte.

Vaner (habittracker for Elisabeth) er bare Android: `vaner-android/`, pakkenavn `no.sparhell.vaner`, workflow `vaner-android.yml` (AAB som GitHub-release `vaner-android`, lastes opp i Google Play Console → Intern testing).
**Vaner: hver ny `versionName` skal ha en oppføring øverst i `vaner-android/app/src/main/assets/patchnotes.json`** (Tor 01.12.2026). Elisabeth ser den i appen etter oppdateringen. Skriv bare om det hun faktisk kan se eller merke nå, i du-form, 1–3 korte punkter.

**Elisabeths data er hellige (Tor 30.11.2026):** Vis aldri Tor (eller andre) noe av Elisabeths data i Vaner: vaner, avkryssinger, chatmeldinger, skjermbilder eller e-post. Les ikke `vaner_data` eller tekst/bilde i `vaner_meldinger` for å vise det til Tor. Vil Tor se hvordan appen ser ut, bruk skjermbildene med oppdiktede data fra workflowen `vaner-skjermbilder.yml` (release `vaner-skjermbilder`, testen `vaner-android/app/src/test/.../Skjermbilder.kt`).

Turnusfilene (R27, .ics) er fjernet fra repoet 01.12.2026 (Tor). Legg aldri turnuser, vaktplaner eller andre jobbdata i repoet – det er offentlig.

**Alltid lik funksjon og design på tvers av plattformene (Tor 2.12.2026, gjelder alle appene):** Har en app flere utgaver (iPhone, Mac, nettside/artefakt, Android), skal de alltid ha de samme funksjonene og det samme designet, tilpasset plattformen (sidemeny og hurtigtaster på Mac, én ting om gangen på telefon). Bygger du noe i én utgave, bygger du det i de andre i samme omgang, eller sier tydelig fra til Tor hva som mangler og hvorfor. Mangler du ser i en utgave, skal du rette uten å bli bedt om det.

**Gjøreliste: iPhone-appen og nettsiden skal alltid være like** i funksjoner og design (Tor 29.11.2026). Endrer du den ene, endrer du den andre i samme omgang.

**Møter: iPhone-appen, Mac-appen og artefakten «Møter» (claude.ai/artifact/EgYcfrGUB6pGZi5CY688ns) skal alltid være like i funksjoner og design** (Tor 2.12.2026): saksliste, program med tider, standpunkt, notater, dokumenter, opptak og referat under saken, «Claude følger med» osv. Artefakten skal se ut som appen (Apples grupperte lister, systemskrift, systemfarger, appens indigo). Endrer du én, endrer du de andre i samme omgang. Kilden til artefakten ligger i `mote-web/artefakt.html`. Publiser aldri artefakten mens Tor tar opp med den.

## Felles kode (`felles/`, fra 3.12.2026)
Kode som flere apper trenger (krasjrapporter, Google-innlogging, Yr – etter hvert kalender, Supabase, gjøremål og poeng) ligger i Swift-pakken `felles/`. **Les `felles/README.md` før du endrer noe der.** Endringer i `felles/` bygger alle appene som bruker den. Lag ikke nye kopier av kode som finnes i `felles/` – bruk pakken. Ser du kode som er kopiert mellom apper, foreslå å flytte den hit.

## Fellesting – ikke endre uten at Tor ber om det
- **Bundle-ID-er.** De er registrert hos Apple og koblet til appene i App Store Connect, og de kan ikke endres der. En ny ID betyr at Tor må lage appen på nytt.
- **`.github/workflows/`** for andre apper enn din egen.
- **Supabase-skjemaet** for tabeller du ikke eier, og `config`-radene `instruks`, `fakta`, `arshjul` og `tody-token-sha256`.
- **`DEVELOPMENT_TEAM = 58JTXHRBED`** og `CODE_SIGN_STYLE = Automatic`.

## Ikke endre etablert design uten å spørre (Tor 30.11.2026, gjelder alle prosjektene)
Endre aldri etablert design, meny, navigasjon eller oppsett som Tor ikke har bedt om å få endret. Gjør bare det Tor ber om. Ser du et problem som gjør at noe etablert bør endres, så si fra og spør Tor først, før du endrer det.

## Designregler for iPhone Duo – SKAL følges (Tor 30.11.2026)
Tor bruker **iPhone Duo**. Før du endrer noe i en iOS-app, les:
1. `design/IOS-DESIGNREGLER.md` – felles regler for alle iOS-appene (søylen til høyre, den lave ytre skjermen, den indre skjermen, følelse og flyt, ikoner og widgeter).
2. `<app>-ios/DESIGN.md` – beslutninger Tor har tatt for akkurat den appen (for eksempel hvor knappene skal stå).

Viktigst: bruk systemets `NavigationStack`/`TabView`/`.toolbar` så knappene havner i søylen til høyre, lag aldri egne linjer øverst eller nederst, lag-ny-knappen nederst i søylen, og stopp/slett aldri der tommelen hviler.

**Gjelder bare når du lager eller endrer apper** (ikke vanlige chatter om andre ting):
- **Også når Tor ber om redesign**, skal du holde deg til designreglene og appens `DESIGN.md`. Redesign betyr å forbedre innenfor det etablerte designspråket, ikke å lage et nytt.
- **Vil du bryte en regel**, må du spørre Tor først og forklare hvorfor det bryter med det etablerte designet, men likevel er bedre. Får du ja, oppdaterer du reglene (og `DESIGN.md`) i samme omgang, så neste chat følger det nye.
- **Ny app:** lag `<app>-ios/DESIGN.md` med en gang, med Tors valg for appen, og følg `design/IOS-DESIGNREGLER.md` fra start.

**Designsjekken** (`.github/scripts/design-sjekk.py`) kjøres først i hvert iOS-bygg og stopper bygget hvis kjente brudd øker. Kjør den lokalt før du pusher: `python3 .github/scripts/design-sjekk.py <app>-ios`. Øk aldri grunnlinja (`design/sjekk-grunnlinje.json`) for å få et bygg gjennom.

**Alle designendringer føres i `design/ENDRINGSLOGG.md`**, så Tor kan gå tilbake. Utgangspunktet før redesignet ligger i grenen `design-for-2026-11-30`.

## Design: appene skal føles som Apples egne apper
Tor vil at alle appene, nå og senere, skal føles som native Apple-apper. Det gjelder oppførselen, ikke bare utseendet: rulling, sveip, sprett og respons skal være som i Mail, Påminnelser, Kalender, Notater og Innstillinger. Følg Apples Human Interface Guidelines. Spør deg selv: «Hvordan ville Apple laget denne skjermen?» Finn den nærmeste Apple-appen og gjør det likt.

**Bruk systemets egne komponenter, ikke hjemmelagde etterligninger:**
- Navigasjon med `NavigationStack` (UIKit: `UINavigationController`). Store titler krymper når du ruller, og sveip fra venstre kant går alltid tilbake. Ingen egne tilbake-knapper eller hamburgermenyer.
- Lister som `List`/`.insetGrouped` (UIKit: `UICollectionView` med list-layout). Sprett og «gummistrikk» ved enden skal virke. Ingen egne scroll-implementasjoner som tar det bort.
- Handlinger på rader med `swipeActions`, både fra høyre og venstre og med fullt sveip (UIKit: `UIContextualAction`), som i Mail.
- `contextMenu` med forhåndsvisning ved langt trykk, ark (`sheet`) med `presentationDetents` og håndtak, `confirmationDialog` for valg og sletting, `.searchable` for søk, `.refreshable` for dra-for-å-oppdatere, verktøylinje og fanelinje fra systemet.
- Systemanimasjoner med fjær (spring) som kan avbrytes midt i, og navigasjonsoverganger fra systemet. Respekter «Reduser bevegelse».
- Haptikk (`sensoryFeedback`, UIKit: `UIFeedbackGenerator`) når noe blir fullført, slettet eller valgt, med samme mønster som Apples apper. Ikke overdriv.

**Utseende:**
- Systemskrift (SF) med Dynamic Type, systemfarger (`label`, `secondaryLabel`, `systemBackground`, appens `tint`), SF Symbols og mørk modus.
- La systemkomponentene gi materialene og «Liquid Glass». Ikke etterlign dem med egne skygger, gradienter eller avrundede kort.
- Ingen Material Design- eller nettsidemønstre: ingen flytende «+»-knapp (FAB), kort med tunge skygger eller hamburgermeny.
- **Unntak: angre-boble** (Tor 1.12.2026): Tor liker en liten boble nederst med «Angre» etter sletting, arkivering og avkryssing, som i Mail/Gmail. Bruk den i stedet for «rist for å angre». Den er ikke en snackbar med annen informasjon – bare kort tekst + «Angre», i ca. 5–6 sekunder.
- **Alle innstillinger ligger i appen** (Tor 1.12.2026), aldri i iPhones Innstillinger-app (ingen Settings.bundle).
- Trykkflater på minst 44 × 44 pt, og VoiceOver-etiketter på knapper uten tekst.

**SwiftUI eller UIKit:** Bruk SwiftUI med systemkomponentene først. Bruk UIKit (eller `UIViewRepresentable`) der SwiftUI ikke gir riktig følelse, for eksempel ved veldig lange lister, presise sveip eller avansert tekstredigering. Brev er bygget om i UIKit (0.4), og der fortsetter du i UIKit.

**Omfang:** Alt nytt du lager og alt du endrer, skal følge dette. Skriv ikke om en hel app eller store skjermer som ikke er en del av oppgaven, uten at Tor ber om det. Ser du noe som bryter tydelig med dette, så foreslå det for Tor.

## Innlogging skal synes, særlig på Mac (Tor 2.12.2026, gjelder all utvikling)
Trenger en app en innlogging for å virke fullt ut (for eksempel gjøreliste-kontoen for regler, filtre, synk eller gjøremål), skal det vises tydelig i hovedvinduet, aldri bare gjemt i Innstillinger. Ved oppstart: be om innlogging med en gang hvis den mangler, og forklar kort hva som ikke virker uten. Så lenge den mangler: en fast, synlig linje med «Logg inn …» (på Mac nederst i sidemenyen). Appen virker ellers som før.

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

## MacBooken som byggemaskin (fra 2.12.2026)
- Self-hosted runnere **`torsmbp`** og **`torsmbp-2`** (etiketter `self-hosted`, `macOS`, `ARM64`) på Tors M5 MacBook Pro (16 GB), installert som tjenester (starter når Tor logger inn). To bygg kan kjøre samtidig (Tor 2.12.2026); maskinvalget teller alle runnere som heter `torsmbp*`.
- `velg-maskin` spør GitHub-API-et med hemmeligheten `RUNNER_TOKEN` (fine-grained token, «Administration: read» på repoet) om runnerne er `online`/`busy`, og leser køen og tidligere byggetider. Mangler tokenet eller feiler sjekken, brukes GitHub – bygget stopper aldri av den grunn.
- **Sikkerhet (repoet er offentlig):** Workflowene starter bare på `push` og `workflow_dispatch`, aldri på `pull_request` eller `pull_request_target`. Legg aldri inn en jobb som kan kjøre fremmed kode på Macen.
- Rydd ikke DerivedData på Macen mellom bygg; det er det som gjør den rask. Steget «Rydd arkiv og eksport» sletter arkiv og eksport etter hvert bygg.
- Bruk aldri `sudo` i Apple-workflowene (Macen har ikke passordløs sudo).
- **Apper som må signeres lokalt** (Gjøreliste iOS, app-grupper): på Macen lager bygget en midlertidig nøkkelring som standard, Xcode lager et ferskt utviklersertifikat der, og `.github/scripts/mac-signering.py` trekker det tilbake etter bygget (og trekker tilbake gamle «for this machine»-sertifikater uten nøkkel). Standard-nøkkelringen settes tilbake etterpå. `.github/scripts/mac-nokkelring.sh` rydder bort gjenglemte bygg-nøkkelringer før og etter bygget, og en vakt i bakgrunnen setter pålogging tilbake etter en time hvis bygget ble drept før oppryddingen (3.12.2026: en gjenglemt «bygg» fikk Macen til å be Tor om et passord ingen kjenner). De andre appene arkiveres usignert og trenger ingen sertifikater på Macen.
- Sover Macen midt i et bygg, feiler det: kjør det på nytt (går til GitHub hvis Macen er borte).

## Supabase
- Alle appene bruker prosjektet `gjoreliste` (`oqdjxiokzjepznvhbvkn`, eu-north-1).
- Budsjett-appen bruker det private skjemaet `budsjett` (ikke PostgREST) via Edge-funksjonen `budsjett`. Se `budsjett-ios/README.md`.
- Tabeller: `mote_moter`, `mote_saker`, `mote_dokumenter`, `mote_samtaler` (Møter, Storage-bøtta `mote`), `tasks`, `waiting`, `events`, `meetings`, `projects`, `wins`, `ctx`, `notes`, `config`, `tody`, `chore_log`, `oppgaveforslag`, `kjoringer`, `endringslogg`, `referat_sessions`, `referat_settings`.
- Radtilgang (RLS) er på for alle tabeller. Nye tabeller skal ha RLS med policyen `owner_all` (`is_owner()`), som de andre.
- `endringslogg` fylles av triggere og skiller Tor (`aktor = 'tor'`, fra appene) fra Claude (`'claude'`, SQL direkte). Legg nye tabeller som Tor endrer fra appene inn i den, med trigger på `logg_endring()`.
- **Angre og backup** (schema `backup`, ikke synlig i API-et): Alle tabeller i alle brukerskjema (`public`, `budsjett` og nye) får automatisk logg-trigger, også nye tabeller. Slettede rader hentes tilbake med `select backup.angre_sletting('tabell', '<tidspunkt>')`. Tabeller utenfor `public` skrives `'budsjett.kontoer'`. Hver 3. time tas et øyeblikksbilde av de små tabellene, og hver natt av alle tabellene. Det tas også et bilde før hver TRUNCATE, DROP TABLE og ALTER TABLE. Bildene beholdes i 14 dager (7 dager for tabeller over 2 MB). En hel tabell settes tilbake med `select backup.gjenopprett_tabell('tabell', '<tidspunkt>')`. Kjør aldri DROP på `backup`-schemaet eller på `endringslogg`.
- **Kobling:** Bruk Supabase-koblingen **«Supabase uten masing»**. Den spør ikke om bekreftelse før sletting, fordi angringen over er sikkerhetsnettet. Ikke spør Tor før du endrer databasen.
- **Nye Supabase-prosjekter:** Kjør `supabase/backup-oppsett.sql` (med `apply_migration`) med en gang prosjektet er laget, før noe annet.
- Appene bruker bare den offentlige *publishable*-nøkkelen og Tors innlogging. Service-nøkler skal aldri inn i koden.

## Sikkerhet – repoet er offentlig
- Ingen API-nøkler, passord, tokens, private nøkler eller personopplysninger i koden eller i commit-meldinger. Hemmeligheter ligger i GitHub Secrets, Supabase eller i appens nøkkelring.
- Nøkler Tor selv skriver inn i en app (for eksempel Gemini), lagres i nøkkelringen på telefonen, ikke i repoet.

## Commits
- Én app per commit når det går. Start meldingen med appens navn, for eksempel «Referat iOS: …».
- Hent siste versjon (`git pull --rebase`) rett før du pusher, siden andre chatter pusher til `main` samtidig.
- Oppdater appens `README.md` når noe Tor må vite endrer seg.
