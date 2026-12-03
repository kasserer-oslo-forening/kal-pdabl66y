# Felles – kode som deles av Tors apper

Startet 3.12.2026 (Tor: «Start arbeidet med å lage det felles»). Appene er fortsatt egne apper med egne navn,
ikoner og bundle-ID-er. Bare koden under panseret deles.

Lokal Swift-pakke (`Package.swift`, produktet `Felles`). Appene kobler den til i Xcode-prosjektet som
`XCLocalSwiftPackageReference` med `relativePath = ../felles`, og har `"felles/**"` i workflowens `paths`,
så en endring her bygger alle appene som bruker pakken.

## Hva som ligger her
| Fil | Innhold | Brukes av |
|---|---|---|
| `Krasjrapport.swift` | Krasjrapporter til Supabase (MetricKit) | Alle iOS- og Mac-appene |
| `GoogleAuth.swift` | «Logg inn med Google» (OAuth + PKCE), fornying av tilgangsnøkler | Almanakk og Brev (iOS/Mac) |
| `Yr.swift` | `DayWeather` og henting av værvarsel fra Yr | Almanakk og Brev (iOS/Mac) |
| `Supabase.swift` | Prosjektadresse og nøkkel, innlogging med Gjøreliste-kontoen (`Supabase.loggInn`/`forny`, `SupabaseOkt`), og `LagretInnlogging` (nøkkelring + fornying) | Alle appene |

## Kalenderen (`felles/Kalender/`, fra 3.12.2026)
`CalendarModels.swift`, `GoogleCalendarAPI.swift` og `CalendarStore.swift` (henting fra Google, hurtigbuffer,
kø uten nett, søk, varsler) er felles for Almanakk og Brev. De er **ikke** en del av Swift-pakken: mappen er lagt
inn som synkronisert mappe (`../felles/Kalender`) i Xcode-prosjektene til Almanakk og Brev (iOS og Mac), så
koden kompileres rett inn i appen og kan bruke appens egne `AccountStore` og `SettingsStore`.
- Hver app har `Services/KalenderApp.swift` med navn, feiltekst og kroker (Almanakk: widgetene).
- Brevs egne ting (egne kalendere, kalenderforslag fra e-post, invitasjoner) ligger i
  `brev-ios/Brev/Services/CalendarStore+Brev.swift` som utvidelse.
- **Skjermene på iPhone er også felles** (`felles/KalenderSkjermer/`, Tor 3.12.2026: «Som Almanakk + e-post»):
  måned, dagspanel og tidslinje, søk, hendelseskort, redigering, kalendersett. Bare i iOS-prosjektene (Almanakk, Brev).
  Brev legger invitasjoner/forslag oppå (`proposal`/`focus` på `CalendarMonthView`, `Forslag.swift`) og gir kontakter fra
  e-posten og fjerner forslag ved lagring via `.environment(\.kalenderTillegg, …)` i `BrevApp`.
  Designsjekken kjøres bare på appmappene – sjekk også `felles/KalenderSkjermer` når du endrer der.
- **Mac-skjermene er også felles** (`felles/KalenderSkjermerMac/`, 3.12.2026): MacMonthView, MacTimeGrid, MacEventDetail
  (med MacDayAgenda og søk), MacEventEditor (med hurtigvinduet), MacVedlegg og MacKalenderUI (Visning, MacUI, MacFlytt).
  Bare i Mac-prosjektene. Almanakk har sitt hovedvindu (`MainView`, sidemeny, møteforslag) og Brev sitt kalendervindu
  (`brev-mac/BrevMac/MacKalenderVindu.swift`) rundt de samme skjermene.
- `GoogleDrive.swift`, `Hurtigtolk.swift`, `KalenderTillegg.swift` og `Dupliser.swift` ligger i `felles/Kalender` (alle fire mål).
  NB: Brev ber ikke om Google Disk-tilgang, så opplasting av vedlegg virker bare i Almanakk.
- Endringer i `felles/Kalender/` bygger bare Almanakk og Brev. Endrer du kalenderlogikken i én av dem,
  gjelder det begge – sjekk at Brev fortsatt virker.

Almanakk og Brev setter sitt eget oppsett ved oppstart i `Services/FellesOppsett.swift`
(Google-tilganger, teksten når innloggingen går ut, og hvor refresh token ligger i nøkkelringen).
Den filen har `@_exported import Felles`, så resten av appen ser typene uten egen `import`.
De andre appene har bare `import Felles` i `<App>App.swift`, der `Krasjrapport.start(app:)` kalles.

## Plan (rekkefølge)
1. ✅ Pilot i Almanakk: Krasjrapport, Google-innlogging, Yr.
2. ✅ Brev bruker de samme filene, og Krasjrapport er felles i alle appene (3.12.2026).
3. ✅ Kalenderlogikken (`felles/Kalender/`) felles for Almanakk og Brev (3.12.2026). Neste: vurdere skjermene.
4. ✅ Innlogging i Supabase felles (3.12.2026). Hver app beholder sin egen oppføring i nøkkelringen, så ingen ble logget ut.
   Senere: logge inn én gang for alle appene (krever delt nøkkelring-gruppe i alle appene), felles REST-kall og lagringskø.
5. Gjøremål og poeng (Gjøreliste, Brev, Møter, Almanakk teller likt).

## Regler
- Bare én chat endrer `felles/` om gangen. Før hver endring: si fra i
  ctx `p-felles` (Supabase) hva du gjør, og før en datert linje i `p-felles-logg` etterpå.
- Alt som er `public` her, er en avtale med alle appene. Endre ikke navn eller oppførsel uten å rette alle brukerne
  i samme commit.
- Bare plattformnøytral kode og logikk. Skjermer (SwiftUI-visninger) blir i appene, der appene skal være unike.
- iOS-spesifikk kode bak `#if os(iOS)`, Mac-spesifikk bak `#if os(macOS)`.
- Pakkens `platforms` må være det laveste minstekravet blant appene (Referat bygges for iOS 17). Nyere API-er bak `if #available`.
- Samle endringer i `felles/` i få push.
- **Hvem bygger når (Tor 3.12.2026):** Almanakk og Brev har `"felles/**"` i workflowens `paths`. De andre har bare
  `felles/Package.swift` og filene de faktisk bruker: Jobb bare `Krasjrapport.swift`; Gjøreliste, Møter, Hjem,
  Budsjett og Referat `Krasjrapport.swift` og `Supabase.swift`. **Tar en app i bruk en ny fil fra `felles/`, legg
  filen inn i appens workflow i samme commit.** Endringer i andre filer bygges da bare i Almanakk og Brev – de fanger
  kompileringsfeil i pakken.
- Ingen hemmeligheter (repoet er offentlig). Den offentlige publishable-nøkkelen er greit.
