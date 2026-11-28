# Regler for Claude i dette repoet

Svar alltid på norsk. Eieren er Tor Sparhell. GitHub-kontoen `kasserer-oslo-forening` er hans private konto, selv om navnet sier noe annet.

Flere Claude-chatter jobber i dette repoet samtidig, gjerne én per app. Jobb bare i mappene til appen du har fått i oppgave. Endre ikke fellesting (se under) uten at Tor har bedt om det.

## Hva som ligger her
| App | iOS-mappe | Nettside (GitHub Pages) | Workflow | Bundle-ID |
|---|---|---|---|---|
| Gjøreliste | `gjoreliste-ios/` | `gjoreliste/` | `gjoreliste-ios.yml` | `no.sparhell.gjoreliste` (+ `.widgets`) |
| Referat (tidl. Møtelogg) | `motelogg-ios/` | `referat/`, `motelogg/` | `referat-ios.yml` | `no.sparhell.motelogg` (+ `.widget`) |
| Jobb | `jobb-ios/` | – | `jobb-ios.yml` | `no.sparhell.jobb` |
| Almanakk (kalender) | `almanakk-ios/` | – | `almanakk-ios.yml` | `no.sparhell.almanakk` |
| Brev (e-post) | `brev-ios/` | `brev/` | `brev-ios.yml` | `no.sparhell.brev` |

`novrlf4snrcbjik7bnan/` er turnusfiler (.ics) med en hemmelig mappesti. Ikke endre navnet og ikke lenk til den.

## Fellesting – ikke endre uten at Tor ber om det
- **Bundle-ID-er.** De er registrert hos Apple og koblet til appene i App Store Connect, og de kan ikke endres der. En ny ID betyr at Tor må lage appen på nytt.
- **`.github/workflows/`** for andre apper enn din egen.
- **Supabase-skjemaet** for tabeller du ikke eier, og `config`-radene `instruks`, `fakta`, `arshjul` og `tody-token-sha256`.
- **`DEVELOPMENT_TEAM = 58JTXHRBED`** og `CODE_SIGN_STYLE = Automatic`.

## Bygg og TestFlight
- Hver app har en workflow som bygger og sender til TestFlight når noe i appens mappe endres på `main`. Den kan også kjøres manuelt (Actions → Run workflow).
- Workflowene bruker `runs-on: xcode-27`. Apple krever iOS 27 SDK fra april 2027, og `macos-26` har bare Xcode 26.6.
- Signering skjer automatisk med App Store Connect-nøkkelen. Hemmelighetene er felles: `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`.
- Byggnummeret settes fra `github.run_number`. Endre `MARKETING_VERSION` ved en ny versjon.
- Legg `ITSAppUsesNonExemptEncryption = NO` i Info.plist (appene bruker bare HTTPS).
- **Ny app:** kopier en eksisterende workflow og bytt navn, `paths`, `concurrency.group`, `PROJECT` og `SCHEME`. Første bygg registrerer bundle-ID-en, men opplastingen feiler med «Error Downloading App Information» til Tor har laget appen i App Store Connect med nøyaktig samme bundle-ID. Bekreft bundle-ID-en med Tor før han lager den.
- **Følge med på bygg uten token** (repoet er offentlig): `https://api.github.com/repos/kasserer-oslo-forening/kal-pdabl66y/actions/runs?per_page=10`, og `…/actions/jobs/<job-id>/logs` for logger.

## Supabase
- Alle appene bruker prosjektet `gjoreliste` (`oqdjxiokzjepznvhbvkn`, eu-north-1).
- Tabeller: `tasks`, `waiting`, `events`, `meetings`, `projects`, `wins`, `ctx`, `notes`, `config`, `tody`, `chore_log`, `oppgaveforslag`, `kjoringer`, `endringslogg`, `referat_sessions`, `referat_settings`.
- Radtilgang (RLS) er på for alle tabeller. Nye tabeller skal ha RLS med policyen `owner_all` (`is_owner()`), som de andre.
- `endringslogg` fylles av triggere og skiller Tor (`aktor = 'tor'`, fra appene) fra Claude (`'claude'`, SQL direkte). Legg nye tabeller som Tor endrer fra appene inn i den, med trigger på `logg_endring()`.
- Appene bruker bare den offentlige *publishable*-nøkkelen og Tors innlogging. Service-nøkler skal aldri inn i koden.

## Sikkerhet – repoet er offentlig
- Ingen API-nøkler, passord, tokens, private nøkler eller personopplysninger i koden eller i commit-meldinger. Hemmeligheter ligger i GitHub Secrets, Supabase eller i appens nøkkelring.
- Nøkler Tor selv skriver inn i en app (for eksempel Gemini), lagres i nøkkelringen på telefonen, ikke i repoet.

## Commits
- Én app per commit når det går. Start meldingen med appens navn, for eksempel «Referat iOS: …».
- Hent siste versjon (`git pull --rebase`) rett før du pusher, siden andre chatter pusher til `main` samtidig.
- Oppdater appens `README.md` når noe Tor må vite endrer seg.
