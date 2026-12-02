# Hjem for Mac

Mac-utgaven av hjem-huben (Tor 2.12.2026). Samme app i App Store Connect som iPhone/iPad («bumhjem», bundle-ID `no.sparhell.hjem`), bygget av `.github/workflows/hjem-mac.yml`.

Den deler data- og synkkoden med iPhone-appen: `hjem-ios/Hjem/API.swift`, `Models.swift`, `Store.swift`, `Vaer.swift` og `Krasjrapport.swift`. Hold dem plattformnøytrale (`#if os(iOS)` rundt UIKit/WidgetKit). Skjermene er egne Mac-skjermer i `HjemMac/`.

## Innhold
- **Sidepanel som i Påminnelser:** Oversikt · Handleliste · Huskeliste · Beskjeder · Gjøremål · Kalender · Sparing · Julegaver · Huset. Tall i sidepanelet for det som venter.
- **Oversikt:** klokke, været med regnvarsel, husk i dag, siste beskjed, kalender i dag og i morgen, handleliste med rask innlegging, gjøremål, sparing med graf og mål, og huset (lys, støvsuger, bilen).
- **Lister:** avkrysning, frist (i dag, i morgen eller dato), høyreklikk, sveip med to fingre, ⌫ sletter, angre-boble nederst (og ⌥⌘Z).
- **Beskjeder:** les alle, tegn med mus eller styreflate (samme strekformat som iPhone, Android og nettsiden).
- **Gjøremål:** hjem-oppgaver med frist i dag og festede oppgaver fra gjørelista; «Fest oppgaver» velger hvilke. Avkrysning krysser av i gjørelista.
- **Kalender:** neste sju dager fra kalenderne på Mac-en (velg hvilke under Innstillinger → Kalendere).
- **Sparing:** bare sparekontoene (`hjem_sparing`), graf siste år, sparemål med «i rute» (lagret i `hjem_innstillinger.sparemal`, som nettsiden også leser).
- **Julegaver:** Elisabeths ark, avkrysning begge veier.
- **Huset:** lys, «Alle av», støvsuger, forvarming av bilen, musikk (spill, neste, volum) og lydbok-scriptet.
- **Menylinjen:** hus-ikonet viser vær, husk i dag, handleliste med rask innlegging og siste beskjed. Appen synker videre derfra når vinduet er lukket.
- **Varsler:** vanlige macOS-varsler om nye beskjeder til deg og ting andre legger på listene (appen henter hvert 20. sekund).
- **Uten nett:** samme kø og lager som iPhone-appen.

Hurtigtaster: ⇧⌘N ny beskjed, ⌘1–9 seksjonene, ⌘R oppdater, ⌥⌘Z angre sletting, ⌘, innstillinger.

Innlogging: be om den ved oppstart; mangler den, står «Logg inn …» nederst i sidepanelet.
