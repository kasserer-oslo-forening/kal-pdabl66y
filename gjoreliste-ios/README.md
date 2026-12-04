# Gjøreliste for iPhone

Samme gjøreliste som nettsiden (`gjoreliste/`), som egen app. Den henter og lagrer alt i Supabase, og bruker listen **«Gjøreliste» i Påminnelser** til Siri og stedsvarsler.

## Bygg i skyen og installer via TestFlight (anbefalt)

Med betalt Apple Developer Program bygges appen av GitHub Actions hver gang noe i `gjoreliste-ios/` endres på `main`, og sendes rett til TestFlight. MacBooken trengs ikke, og appen utløper ikke etter 7 dager.

- **Oppsettet** ligger i `.github/workflows/gjoreliste-ios.yml`.
- **Hemmeligheter** (Settings → Secrets and variables → Actions): `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (hele .p8-fila) og `APPLE_TEAM_ID`.
- **Byggnummeret** settes automatisk fra GitHub (`run_number`). Versjonsnummeret (`MARKETING_VERSION`) endres i prosjektet når det er en ny versjon.
- **Kjøre manuelt:** Actions → «Gjøreliste iOS → TestFlight» → Run workflow.
- **På iPhonen:** installer appen TestFlight. Nye bygg dukker opp der 5–20 minutter etter at bygget er ferdig.

## Slik bygger du appen på Mac (gammel måte, gratis Apple-ID)

1. **Hent filene:** Last ned dette repoet som ZIP (grønn «Code»-knapp → Download ZIP) og pakk det ut.
2. **Åpne prosjektet:** Dobbeltklikk på `gjoreliste-ios/Gjoreliste.xcodeproj`.
3. **Signering:** Klikk på prosjektet → target **Gjoreliste** → fanen **Signing & Capabilities** → *Team* → velg Apple-ID-en din (*Personal Team*).
   Klager Xcode på bundle-ID-en, kan du endre den til for eksempel `no.sparhell.gjoreliste2`.
4. **Installer:** Koble til iPhonen med kabel, velg den øverst i Xcode og trykk ▶︎ (Run).
   Utviklermodus og «Stol på utvikleren» har du allerede slått på for Møtelogg.
5. **Logg inn** med e-posten og passordet du laget på nettsiden («Lag passord» nederst i lista).
6. Svar **Tillat full tilgang** når appen spør om Påminnelser.

Med gratis Apple-ID må appen installeres på nytt fra Xcode hver 7. dag. Dataene ligger i Supabase, så ingenting forsvinner.

**Hvis prosjektfila ikke vil åpne:** Lag et nytt prosjekt i Xcode (*File → New → Project → iOS → App*, navn `Gjoreliste`, SwiftUI, Swift, Storage: None). Slett `ContentView.swift` og `GjorelisteApp.swift` som Xcode lagde, og dra inn filene fra `gjoreliste-ios/Gjoreliste/` (huk av *Copy items if needed*). Under fanen **Info** legger du til *Privacy - Reminders Full Access Usage Description* med en kort tekst. Sett *Minimum Deployments* til iOS 17.

## Slik virker appen

- **Nå:** de samme oppgavene øverst som på nettsiden, med poeng og dagsmål på 100. Resten ligger under «Vis resten».
- Trykk på **sirkelen** for å krysse av. Du kan angre i seks sekunder.
- **Sveip** mot venstre for «I morgen» eller «Stryk», og mot høyre for «Gjort».
- Trykk på **teksten** for detaljer, kilder («Hvor kommer dette fra») og flere valg.
- Det du skriver inn, får `needs_triage = true`, så Claude sorterer det inn.
- Dra ned for å oppdatere. Appen henter også nytt når du åpner den.

## Widgeter

Hold fingeren på låseskjermen eller hjemskjermen → **Tilpass** → **Legg til widgets** → **Gjøreliste**.

- **Låseskjerm:** «Åpne Gjøreliste» (bare ikonet), «Neste oppgave» (bred, viser øverste oppgave) og en linje over klokka.
- **Knapp på låst skjerm:** I kontrollsenteret eller nederst på låseskjermen kan du legge til knappen «Gjøreliste», som åpner appen.
- **Hjemskjerm:** liten, middels og stor. Trykk på sirkelen for å krysse av rett fra widgeten, og på teksten for å åpne oppgaven.

Widgetene viser det appen sist hentet. Avkrysninger fra en widget sendes til databasen neste gang appen åpnes. Appen og widgetene deler data gjennom App Group-en `group.no.sparhell.gjoreliste`.

## Apple Watch og Smart Stack (1.5.3, 4.12.2026)
Klokkeappen **GjorelisteKlokke** (`no.sparhell.gjoreliste.watchkitapp`) bygges inn i iPhone-appen og installeres på klokka sammen med den. Den har widgetene **Neste oppgave** (rektangulær, linje, hjørne) og **Dagsmålet** (rund, rektangulær), og en enkel liste i appen.
- iPhone-appen (og Mac-appen) legger widget-øyeblikksbildet i tabellen `klokke` (rad `gjoreliste`) hver gang lista endres.
- Klokka får en egen tilfeldig nøkkel fra iPhonen via WatchConnectivity (`Gjoreliste/Klokke.swift`). Databasen lagrer bare sha256 (`klokke_nokler`), og RPC-en `klokke_hent(app, nokkel)` gir bare den ene raden.
- Widgeten henter selv hver halvtime (`Klokke/KlokkeData.swift`) og setter relevans, så Smart Stack viser den når det er noe å gjøre i dag, og øverst når en oppgave med klokkeslett dukker opp.
- Første gang: åpne Gjøreliste på iPhonen (og gjerne klokkeappen én gang) så nøkkelen kommer over.
- Kode: `GjorelisteKlokke/`, `GjorelisteKlokkeWidgets/`, `Klokke/` (delt), og `felles/Sources/Felles/Supabase.swift` kompileres rett inn (pakken støtter ikke watchOS).

## Påminnelser

Appen lager listen **«Gjøreliste»** i Påminnelser. Fra 1.5 (Tor 3.12.2026) er den ikke en kopi av gjørelista – Tor vil ikke ha to like apper eller flere varsler:

- **Bare oppgaver med sted** (kolonnen `sted`, jsonb `{navn, lat, lon, radius}`) ligger i Påminnelser, uten dato, med varselet «Når jeg kommer fram» (standard 150 m). Det er det eneste varselet. Krysser du den av, blir oppgaven gjort.
- **Siri inn:** «Hei Siri, minn meg på at jeg har tatt oppvasken» blir hentet inn og krysset av; «minn meg på å …» blir en ny oppgave Claude sorterer. Påminnelsen forsvinner fra Påminnelser etterpå.
- **Siri med sted:** «Minn meg på å kjøpe melk når jeg kommer til butikken» blir en oppgave med stedet fra Siri, og påminnelsen blir liggende med stedsvarselet.
- Andre oppgaver legges aldri i Påminnelser. Gamle påminnelser fra før 1.5 ryddes bort ved første synk.

Synkingen skjer når appen er åpen eller kommer fram på skjermen. Den kan slås av i menyen øverst til høyre. Koblingen lagres i kolonnen `reminder_id` i tabellen `tasks`.

## Teknisk

- Ren SwiftUI og EventKit for iOS 17. Ingen eksterne pakker: appen snakker med Supabase over HTTPS (Auth og PostgREST), og innloggingen lagres i nøkkelringen.
- Nøkkelen i `API.swift` er den offentlige *publishable*-nøkkelen. Dataene er beskyttet av innlogging og radtilgang i databasen (bare Tors e-postadresser).

## Uten nett og konflikt med Claude (1.1, samme på nettsiden)
- **Alt virker uten nett:** avkrysning, utsett, stryk, nye oppgaver, hurtigknappene, kjedene, sletting og innstillinger vises med en gang og legges i en kø (iPhone: i `gjoreliste-cache.json`; nettsiden: `localStorage` `gl-ko`). Køen sendes i rekkefølge når det er nett, og overlever at appen lukkes.
- **Konflikt med Claude-kjøringene:** en endring sender bare feltene du faktisk endret. Har Claude endret andre felt i mellomtiden (viktighet, hast, tekst, dato), blir de stående. Endrer dere samme felt, vinner den som kom sist.
- **Nettsiden uten nett:** siden kan åpnes uten nett (`sw.js`), viser lista slik den sist var (`gl-kopi`) og sier fra at endringene sendes når nettet er tilbake. supabase-js ligger i `vendor/` med SRI.

## Endre tekst og søk (1.3, 2.12.2026 – likt på nettsiden)
- **Endre tekst:** i detaljene skriver du rett i tittelen og notatet, som i Påminnelser. Lagres når du trykker retur eller går ut av feltet, og kan angres. På nettsiden: «Endre tekst» i en åpen oppgave.
- **Søk:** dra ned i lista (eller søkefeltet på den indre skjermen) og skriv. Søker i tittel og notat i alle oppgavene: åpne først, så gjort og strøket (dempet). På nettsiden: feltet «Søk i oppgavene» i Nå.
- `Store.endreTekst` og `Store.sok` ligger i den delte `Store.swift`, så Mac-appen kan bruke dem.
