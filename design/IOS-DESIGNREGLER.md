# Designregler for Tors iOS-apper (iPhone Duo)

Gjelder **alle** iOS-appene i repoet: Gjøreliste, Referat, Almanakk, Brev, Budsjett, Jobb og Hjem, og nye apper. Vedtatt av Tor 30.11.2026 etter design-reviewen «Tors iOS-apper på iPhone Duo».

Disse reglene kommer i tillegg til designreglene i `CLAUDE.md`. Hver app har i tillegg sin egen `DESIGN.md` med beslutninger bare for den appen. **Les begge før du endrer noe i en app.** Bryter en oppgave med en regel her, så spør Tor før du gjør det.

Byggene stopper automatisk når kjente brudd øker (se «Designsjekken» nederst).

## 1. Tor bruker iPhone Duo
- **Ytre skjerm:** 466 × 678 pt. Bredere og 174 pt lavere enn en iPhone 17. Høyden er det knappe.
- **Indre skjerm:** 669 × 951 pt, bred i begge retninger (regular × regular), som en iPad. Bretten går rett ned midt på skjermen.
- Design for den ytre skjermen først, og vis ett nivå mer på den indre (liste + innhold side om side).

## 2. Søylen til høyre (ytre skjerm, og indre skjerm liggende)
Systemet flytter verktøylinja, navigasjonen og fanelinja til en søyle langs høyre kant. **Det skjer bare med systemets egne stolper.**
- Bruk `NavigationStack`/`NavigationSplitView`, `.toolbar` og `TabView`. Lag aldri egne linjer øverst eller nederst (`safeAreaInset`, egne `HStack`-linjer med knapper). De blir liggende vannrett og spiser høyden.
- Bygg alltid med **Xcode 27.1 eller nyere** (iOS 27.1-SDK). Med 27.0 får appen ikke søylen. Workflowene stopper bygget ved feil versjon.
- **Rekkefølge i søylen, ovenfra og ned:** kamera, klokke og status (systemet) → navigasjon (Tilbake/Lukk) → hjelpeknapper (søk, «…») → mellomrom → knappene som før lå i bunnlinja → fanelinja nederst.
- **Lag-ny-knappen ligger nederst i søylen, der tommelen hviler** (Tor 30.11.2026): Ny oppgave, Ny hendelse, Ny e-post, Ny beskjed. Uthevet (`.borderedProminent`/prominent), med symbol og tittel.
- **Handlinger som ikke kan angres, ligger IKKE der tommelen hviler** (Tor 30.11.2026): Stopp opptak, Slett, Send. De står øverst i søylen eller krever bekreftelse, så de ikke trykkes ved et uhell, særlig når tastaturet er oppe.
- Gi hver knapp et SF Symbol **og** en tittel (`Label`). Søylen viser symbolet; tittelen brukes i «…» når det blir trangt.
- Ikke lag mellomrom selv (`ToolbarSpacer(.fixed)`). Grupper med `ToolbarItemGroup`.
- Viktige knapper og knapper med merke får høy `visibilityPriority`, så de blir stående når plassen tar slutt.
- Brede ting (tekstknapper, segmentkontroller, søkefelt, tekstmenyer) kan ikke ligge i søylen. Legg dem i innholdet eller bruk `toolbarTitleMenu`.
- Fanelinja: Maks 4 faner + søk (`Tab(role: .search)`) på den ytre skjermen. Flere sider → `.tabViewStyle(.sidebarAdaptable)`, så de blir et sidepanel på den indre skjermen.

## 3. Plass i høyden
- Tittel og nøkkeltall på én linje der det går. Ingen store hero-bokser før innholdet starter (unntak: Gjøreliste-toppen, se appens `DESIGN.md`).
- Status som «Hentet for 2 t siden» og «Innlogget som …» hører hjemme i undertittelen (`navigationSubtitle`) eller i Innstillinger, ikke som rader.
- Dra-for-å-oppdatere (`.refreshable`) i stedet for egne oppdater-rader.

## 4. Den indre skjermen
- Bruk `NavigationSplitView` (liste + innhold) der appen har lister med detaljer, som Mail og Påminnelser.
- Kontroller som hører til en kolonne, står over den kolonnen. Bare den ytterste kolonnen får søylen.
- Legg skillet mellom kolonnene midt på skjermen (ved bretten), og bruk et partall antall kolonner.
- Bruk `.inspector` for detaljer ved siden av en tabell i stedet for et ark.
- Den indre skjermen bryr seg ikke om låst retning. Appen må se riktig ut liggende, også om den er låst til stående på iPhone.
- Ikke bruk `UIRequiresFullScreen` (da blir appen skalert og kan ikke deles med andre apper).
- Ikke bruk `UIScreen.main`. Bruk vinduets størrelse, `GeometryReader` eller size classes.

## 5. Følelse og flyt
- Trykk med `Button`, ikke `onTapGesture` (trykkmarkering, VoiceOver og riktig respons).
- Haptikk (`sensoryFeedback`) når noe blir fullført, valgt, slettet eller startet/stoppet. Ikke overdriv.
- Fjær-animasjoner fra systemet som kan avbrytes. Ingen faste pauser med `DispatchQueue.main.asyncAfter` for å vente på et ark.
- Respekter «Reduser bevegelse» (`accessibilityReduceMotion`): glidende og spretne animasjoner blir toning.
- `.scrollDismissesKeyboard(.interactively)` der det finnes tekstfelt i lister.
- Lyd bare der Apple bruker lyd (e-post sendt i Brev), og den følger lydbryteren.
- Lister som oppdateres mens du leser (transkripsjon, chat), følger bunnen bare når du allerede er der.

## 6. Tekst og utseende
- Systemskrift med Dynamic Type. Ingen faste `.font(.system(size:))` i ny kode. `.monospacedDigit()` for tall, ikke `.monospaced()`.
- Norsk overalt («Uke 49», ikke «CW 49»). SF Symbols, ikke tegn som ★ ☆ ↓.
- Systemfarger og appens `tint`. Hver app har én tydelig farge (se appens `DESIGN.md`).

## 7. Utenfor appen
- **Ikon:** lagdelt ikon fra Icon Composer (`.icon`) med lys, mørk, tonet og klar variant. Ingen tekst i ikonet. Ingen to apper med samme farge og motiv.
- **Widgeter** for det du vil se uten å åpne appen. **Live Activities** for noe som pågår (opptak, vakt). **App Shortcuts** for de vanligste handlingene. **Varsler med knapper** der du kan gjøre noe direkte.
- Tomme tilstander med `ContentUnavailableView`.

- **Widgetdata (1.12.2026):** Appen skriver et lite øyeblikksbilde som widgeten leser. De fleste appene signeres i skyen ved opplasting (usignert arkiv), og det tåler **ikke app-grupper**. Bruk derfor en delt nøkkelring-gruppe `58JTXHRBED.no.sparhell.<app>.widget` med «bare denne enheten» (Jobb bruker Almanakks gruppe). Appens egen gruppe `58JTXHRBED.no.sparhell.<app>` står først i `keychain-access-groups`, så innlogginger lagres der som før. Workflowen må signere `.appex` og appen med rettighetene før opplasting (steget «Legg rettighetene inn i arkivet»). Beløp, avsendere og emner merkes `.privacySensitive()`. Gjøreliste og Referat signeres fortsatt vanlig og kan bruke app-grupper.

## 7b. Bruk, redigering og sletting (Tor 1.12.2026, fra rapporten «bruk, redigering, varsler og innstillinger»)
- **Hovedhandlingen øverst i arket** når du trykker på en ting (Gjort, Svar, Del). Detaljer og forklaringer under, gjerne bak «Vis hvorfor».
- **Langt trykk på alle rader** med 3–5 handlinger, Slett sist i rødt. Samme handlinger som sveipene.
- **Angre-boble nederst** (som Mail) etter sletting, arkivering og avkryssing – ikke risting. Det som er verdifullt og ikke kan hentes tilbake (et opptak, en hendelse, nullstilling av budsjettet), spør i tillegg først.
- **Redigering:** trykk rett på feltet for å endre (Tor er vant til det). I tillegg en liten «Rediger»-knapp, ikke stor.
- **Varsler med knapper** når du kan gjøre noe uten å åpne appen.
- **Innstillinger ligger alltid i appen**, aldri i iPhones Innstillinger-app. Det du endrer ofte, i menyer; resten i et ark med få grupper på første side.
- **SF Symbols, aldri tegn** (☆, ↓, ★) på knapper. **Ark med felt**, ikke varselbokser, når du fyller inn mer enn ett felt.

## 8. Endringer skal kunne angres
- Alle designendringer etter reviewen føres i `design/ENDRINGSLOGG.md`: hva, hvorfor, commit, og hvordan det tilbakestilles.
- Utgangspunktet før redesignet ligger i grenen `design-for-2026-11-30`. Ber Tor om å gå tilbake, hent filene derfra (`git checkout design-for-2026-11-30 -- <sti>`) eller reverter commitene i loggen.

## Designsjekken i byggene
`.github/scripts/design-sjekk.py` kjøres først i hver iOS-workflow.
- **Forbudt** (stopper alltid): `UIRequiresFullScreen`, flytende «+»-knapp.
- **Sperret** (antallet per app kan bare gå ned): `UIScreen.main`, `ToolbarSpacer(.fixed)`, `tabBarMinimizeBehavior(.never)`, `.font(.system(size:))`, `.monospaced()`, `onTapGesture`, `asyncAfter`, skjult navigasjonslinje, skjult tilbake-knapp, egne linjer med `safeAreaInset(edge: .top/.bottom)`.
- **Påkrevd:** `TabView` i Jobb og Budsjett.
- Grunnlinja står i `design/sjekk-grunnlinje.json`. Når du rydder bort brudd: `python3 .github/scripts/design-sjekk.py --senk <app>-ios` og commit fila. **Øk aldri grunnlinja for å få et bygg gjennom.** Det kan bare Tor godkjenne.
- Kjør sjekken lokalt før du pusher: `python3 .github/scripts/design-sjekk.py <app>-ios`.
