# Felles – kode som deles av Tors apper

Startet 3.12.2026 (Tor: «Start arbeidet med å lage det felles»). Appene er fortsatt egne apper med egne navn,
ikoner og bundle-ID-er. Bare koden under panseret deles.

Lokal Swift-pakke (`Package.swift`, produktet `Felles`). Appene kobler den til i Xcode-prosjektet som
`XCLocalSwiftPackageReference` med `relativePath = ../felles`, og har `"felles/**"` i workflowens `paths`,
så en endring her bygger alle appene som bruker pakken.

## Hva som ligger her
| Fil | Innhold | Brukes av |
|---|---|---|
| `Krasjrapport.swift` | Krasjrapporter til Supabase (MetricKit) | Almanakk iOS/Mac |
| `GoogleAuth.swift` | «Logg inn med Google» (OAuth + PKCE), fornying av tilgangsnøkler | Almanakk iOS/Mac |
| `Yr.swift` | `DayWeather` og henting av værvarsel fra Yr | Almanakk iOS/Mac |

Hver app setter sitt eget oppsett ved oppstart, se `almanakk-ios/Almanakk/Services/FellesOppsett.swift`
(Google-tilganger, teksten når innloggingen går ut, og hvor refresh token ligger i nøkkelringen).
Den filen har `@_exported import Felles`, så resten av appen ser typene uten egen `import`.

## Plan (rekkefølge)
1. ✅ Pilot i Almanakk: Krasjrapport, Google-innlogging, Yr.
2. Brev går over til de samme filene (har nesten like kopier), deretter Krasjrapport i alle de andre appene.
3. Kalenderen: `CalendarModels`, `GoogleCalendarAPI`, `CalendarStore` fra Almanakk og Brev slås sammen hit
   (de har glidd fra hverandre – må gjøres med omhu).
4. Supabase-tilgang, lagringskø uten nett, innlogging med Gjøreliste-kontoen.
5. Gjøremål og poeng (Gjøreliste, Brev, Møter, Almanakk teller likt).

## Regler
- Bare én chat endrer `felles/` om gangen. Før hver endring: si fra i
  ctx `p-felles` (Supabase) hva du gjør, og før en datert linje i `p-felles-logg` etterpå.
- Alt som er `public` her, er en avtale med alle appene. Endre ikke navn eller oppførsel uten å rette alle brukerne
  i samme commit.
- Bare plattformnøytral kode og logikk. Skjermer (SwiftUI-visninger) blir i appene, der appene skal være unike.
- iOS-spesifikk kode bak `#if os(iOS)`, Mac-spesifikk bak `#if os(macOS)`.
- Ingen hemmeligheter (repoet er offentlig). Den offentlige publishable-nøkkelen er greit.
