# Gjøreliste for Mac

Mac-utgaven av Gjøreliste (Tor 2.12.2026). Den deler data- og logikkoden med iPhone-appen
(`gjoreliste-ios/Gjoreliste/API.swift`, `Ko.swift`, `Score.swift`, `Store.swift`, `Krasjrapport.swift` og `Shared/WidgetShared.swift`),
mens skjermene er egne Mac-skjermer i `GjorelisteMac/`.

- **Tre kolonner som Påminnelser:** poengtoppen og listene (I dag, Gjøremål, Husarbeid, Senere i dag, I morgen, Senere, Gjort i dag, prosjekter) | oppgavene | oppgaven.
- **Samme lister, score, viktighet og innstillinger** som iPhone og nettsiden (lagret i Supabase).
- **Dra og slipp** oppgaver til en liste i sidepanelet: utsett, hent tilbake, huk av eller bytt prosjekt.
- **Sveip med to fingre** på styreflaten: til venstre stryker, til høyre utsetter til i morgen.
- **Høyreklikk** en oppgave: gjort, i morgen, mandag, viktighet, flytt til prosjekt, kopier tekst, stryk.
- **Husarbeid-kjedene** (oppvask, klesvask, søppel) som menyer i verktøylinja og i menyen Husarbeid.
- **Angre-boble** nederst, og ⌘Z.
- **Søk** i oppgavene (⌘F).
- **Innstillinger** (⌘,): lista, standard viktighet, hvor mye frist/hast/venting teller, historikk for husarbeid, kontoer.

Hurtigtaster: ⌘N ny oppgave (⌘↩ gjort med en gang, ⌥↩ neste), ⌘↩ gjort, ⌘T i morgen, ⇧⌘T mandag, ⌥⌘1–5 viktighet,
⌥⌘S viktig for meg, ⌘⌫ stryk, ⌘Z angre, ⌘R oppdater, ⌘1–7 listene.

Påminnelser synkes ikke fra Mac-en (det gjør iPhone-appen), så oppgavene ikke blir doble.
Bundle-ID er den samme som iPhone-appen (`no.sparhell.gjoreliste`), så Mac-utgaven er samme app i App Store Connect.
Bygges av `.github/workflows/gjoreliste-mac.yml`.
