# Endringslogg for redesignet (fra 30.11.2026)

Alt som endres etter design-reviewen, føres her, så Tor kan si «gå tilbake til hvordan det var».

**Utgangspunktet** ligger i grenen `design-for-2026-11-30` (commit `5529480`, 30.11.2026 kl. 22:35), slik alle appene var rett før redesignet startet.

## Slik går du tilbake
- **Én app helt tilbake:** `git checkout design-for-2026-11-30 -- <app>-ios/` (og `gjoreliste/` for Gjøreliste-nettsiden), commit og push. Appen bygges på nytt automatisk.
- **Én endring tilbake:** `git revert <commit>` for commiten i tabellen under.
- Ber Tor om å gå tilbake: gjør det, skriv det i tabellen («Tilbakestilt»), og senk eller hev ikke designsjekkens grunnlinje uten å si fra.

## Endringer
Nyeste øverst.

| Dato | App | Endring | Hvorfor | Commit | Status |
|---|---|---|---|---|---|
| 01.12.2026 | Brev | Innstillinger → Varsler: ny seksjon «Varsel med en gang» med bryteren «Ekte push» (og eventuelle feil per konto). Innstillinger → Gjøremål: «Gjøreliste-konto» (iPhone), fanen «Gjøreliste» på Mac. | Tor ba om ekte push og om å fjerne den felles nøkkelen | se `git log -- brev-ios/` (Brev iOS 0.27) | Aktiv |
| 30.11.2026 | Brev | Skrivevindu: Til/Kopi/Fra/Emne foldes sammen til én linje når du skriver i teksten (trykk for å åpne). Ved Send øverst i søylen: «Legg ved» (bilder/filer) og «Minimer». Minimerte utkast blir egne knapper øverst i søylen i innboks og lesevisning. Lesevisning: «Videresend» som egen knapp ved «Svar» nederst i søylen; arkivert e-post får «Til innboks» i stedet for «Arkiver». Arkiver/slett/flytt går tilbake til lista med en gang. | Tor: se mer tekst når han skriver, bruker videresending mye, arkivering føltes treg, trenger vedlegg, minimere utkast og ta e-post ut av arkivet | se `git log -- brev-ios/` (Brev iOS 0.25) | Aktiv |
| 30.11.2026 | Jobb | Ny seksjon «Personvern» nederst i Innstillinger med «Slett alt på denne telefonen» (med bekreftelse) | Tor: Jobb skal kunne deles med kolleger og bare lagre sensitivt lokalt | se `git log -- jobb-ios/` | Aktiv |
| 30.11.2026 | Budsjett | Rad «Uten nett – tallene er fra …» øverst i budsjettet når tallene kommer fra telefonen | Tor: lokal mellomlagring; viktig å se at tallene ikke er ferske | se `git log -- budsjett-ios/` | Aktiv |
| 30.11.2026 | Referat | Knappen «Transkriber på nytt» (eller «N bit(er) venter») til høyre for overskriften «Transkripsjon» i et lagret opptak | Tor: lyden skal aldri gå tapt, og et opptak skal kunne transkriberes på nytt | se `git log -- motelogg-ios/` | Aktiv |
| 30.11.2026 | Hjem | Rad «Uten nett» øverst i lista (iOS) / kort øverst (Android) når henting feiler: alder på dataene og antall endringer som venter | Tor: Hjem må virke uten nett og vise feilmelding | se `git log -- hjem-ios/ hjem-android/` | Aktiv |
| 30.11.2026 | Jobb | Fanene blir sidepanel på den indre skjermen (`.tabViewStyle(.sidebarAdaptable)`); dra-for-å-oppdatere på nettsidene | Design-review: alle ni sidene synlige på indre skjerm; føles som Safari | se `git log -- jobb-ios/` | Aktiv |
| 30.11.2026 | Alle | Felles designregler (`design/IOS-DESIGNREGLER.md`), `DESIGN.md` per app og designsjekk i alle iOS-byggene | Tor: reglene skal ikke glemmes av senere chatter; Jobb-søylen falt tilbake i noen bygg | se `git log -- design/` | Aktiv |
| 30.11.2026 | Gjøreliste | DESIGN.md: topp variant A er standard, B som valg i Innstillinger; husarbeid som egen seksjon under gjøremålene er standard | Bare dokumentasjon |
| 30.11.2026 | Gjøreliste (app + nett) | Ny topp: A «Poengtavla» (stort tall, +N, fremdrift, streak, gjort, ukas beste) som standard, B «Dagens strekning» (tog mot dagsmålet) i Innstillinger → Toppen, grønt feiringskort når dagsmålet nås. Innstillingen `topp` i config-raden. | `git checkout design-for-2026-11-30 -- gjoreliste-ios/ gjoreliste/` |
| 30.11.2026 | Almanakk | «+» (ny hendelse) og Kalendere flyttet nederst i søylen (`.bottomBar`), søk øverst. Innstillinger flyttet inn i Kalendere-arket (tannhjul øverst til venstre). | `git checkout design-for-2026-11-30 -- almanakk-ios/` |
| 30.11.2026 | Brev | «Ny e-post»/«Ny hendelse» flyttet nederst i søylen (`.bottomBar`). Resten av søylen uendret. | `git checkout design-for-2026-11-30 -- brev-ios/` |
| 30.11.2026 | Referat | Rask velger for språkmodell (✨) øverst i opptaket og i et lagret opptak. Stopp flyttet fra den store røde knappen til øverst i søylen, og må bekreftes («Stopp og lag referat» / «Fortsett opptaket»). Den store knappen er nå bare Start; under opptak vises en lydbølge. Haptikk ved start og stopp. | `git checkout design-for-2026-11-30 -- motelogg-ios/` |
| 30.11.2026 | Hjem (iPad) | Ny veggvisning på iPad: store fliser – klokke, vær (med regnvarsel og hver 3. time), husk i dag, siste beskjed, kalender i dag og i morgen (fra kalenderne på iPaden, ny tilgang), handleliste. Erstatter de tre listene. iPhone uendret. | `git checkout design-for-2026-11-30 -- hjem-ios/` |
| 30.11.2026 | Alle 7 iOS-apper | Nye appikoner med lys, mørk og tonet variant (AppIcon-light/-dark/-tint.png i AppIcon). Gamle ikoner ligger i før-grenen. | `git checkout design-for-2026-11-30 -- <app>-ios/<App>/Assets.xcassets/AppIcon.appiconset` |
| 1.12.2026 | Jobb | Dagsverk ryddet: systemfarger (lys/mørk), alle oppgaver i én gruppert liste med skillelinjer, overskrift «Oppgaver», pågående oppgave med grønn kant, skjemaet uten stiplet ramme, runde knapper, vognopptak som tolinjes rad, ferdig-tid samlet med oppmøte. Bare CSS og litt oppsett i `topas-skall.js`. | `git checkout design-for-2026-11-30 -- jobb-ios/Jobb/Scripts/topas-skall.js` |
| 1.12.2026 | Gjøreliste | Siri/Snarveier: «Legg til i Gjøreliste» og «Hvor mange poeng har jeg i Gjøreliste». Kjede-varslene har knappene «Gjort» og «I morgen». Varsler vises også mens appen er åpen. | `git revert` på commiten |
| 1.12.2026 | Hjem | Siri/Snarveier: «Legg til på handlelista i Hjem» og «Husk i Hjem». | `git revert` på commiten |
| 1.12.2026 | Referat | Live Activity: opptaket vises i Dynamic Island og på låseskjermen med klokke som teller. Ingen stoppknapp der (med vilje). | `git revert` på commiten |
| 1.12.2026 | Hjem | Ny widget-utvidelse HjemWidgets (no.sparhell.hjem.widgets, app-gruppe group.no.sparhell.hjem): handleliste og husk i dag på Hjem-skjermen, låseskjermen og i StandBy. | `git revert` på commiten |
| 1.12.2026 | Jobb | Ny widget-utvidelse JobbWidgets (no.sparhell.jobb.widgets, data via den delte nøkkelringen fordi Jobb signeres i skyen): «Neste tog» med oppmøte, tog og strekning, også på låseskjermen. Skallet sender nå stasjoner og dagsverknummer til appen. | `git revert` på commiten |
| 1.12.2026 | Budsjett | Ny widget-utvidelse BudsjettWidgets (no.sparhell.budsjett.widgets, app-gruppe group.no.sparhell.budsjett): «Klar til fordeling», kategorier over budsjett og transaksjoner å se på. Beløpene skjules på låst skjerm. | `git revert` på commiten |
| 1.12.2026 | Brev | Ny widget-utvidelse BrevWidgets (no.sparhell.brev.widgets, app-gruppe group.no.sparhell.brev): uleste fra ekte personer (ikke nyhetsbrev/noreply), også på låseskjermen. Avsender og emne skjules på låst skjerm. | `git revert` på commiten |
| 1.12.2026 | Budsjett | Godkjent Duo-design: måneden som tittel med meny (Forrige/Neste/Denne), «Klar til fordeling» som rolig linje med grønn/rød prikk i stedet for helgrønt felt, kolonnetitlene som første rad i lista, innboksen med systemmerke, «Fordel automatisk» uthevet nederst i søylen, og kategorien i panel til høyre på den indre skjermen. | `git checkout design-for-2026-11-30 -- budsjett-ios/Budsjett/BudsjettView.swift` |
| 1.12.2026 | Almanakk og Brev (kalenderen) | Månedsnavnet lavere (title2 i stedet for 34 pt) og som knapp til i dag, ukedager som én bokstav (M T O T F L S), ukenummer bare som tall (ikke «CW»). | `git revert` på commitene |
| 1.12.2026 | Brev | Innstillinger flyttet fra søylen inn i ☰-menyen (nederst). Søkefeltet blir i topplinja (Tor), bredden regnes ut fra lista i stedet for UIScreen.main. Rydding: ToolbarSpacer etter X, asyncAfter i e-postvisningen, VoiceOver på e-postoverskriften. | `git revert` på commiten |
| 1.12.2026 | Referat | Sletting av opptak: sveip eller langt trykk → «Slette opptaket?» → angre-boble i 6 s før det slettes. Langt trykk på opptak: Del referatet. Notater slettes med langt trykk (ikke liten «Slett»-knapp). Sammendraget står øverst når opptaket er stoppet. Varsel «Referatet er klart» når appen ligger i bakgrunnen. | `git revert` på commiten |
| 1.12.2026 | Gjøreliste (app + nett) | Oppgavearket: «Gjort» og «I morgen» øverst, scoren med delene bak «Vis hvorfor», Viktig/Kan vente med symboler i stedet for ☆ og ↓. Langt trykk på en oppgave: Gjort, I morgen, Viktighet, Åpne, Stryk (nettsiden: høyreklikk åpner detaljene). Innstillinger: lista først, husarbeidshistorikken lenger ned. | `git revert` på commiten |
| 1.12.2026 | Almanakk | Hendelsen: liten «Rediger»-knapp og ⋯-meny (Del, Slett hendelse) øverst; trykk rett på feltene virker som før. Langt trykk på hendelse i måneden: Åpne, Del. Varsler har «Om 10 min» og «Vis veien» (når hendelsen har sted). | `git revert` på commiten |
| 1.12.2026 | Budsjett | «Nullstill fordelingen» spør først. | `git revert` på commiten |
| 1.12.2026 | Jobb | TPO-varsler har knappen «Åpne TPO». Langt trykk på et tog i Dagsverk: meny med Vis toget, Vognopptak, Hent lokparkering på nytt. | `git revert` på commiten |
| 1.12.2026 | Hjem | Sletting på handlelista/huskelista: angre-boble i 6 s. Langt trykk på en rad: Ferdig, Slett. Innstillinger → Kalendere på veggen: velg hvilke kalendere iPaden viser. | `git revert` på commiten |
| 1.12.2026 | Almanakk | Langt trykk på hendelse: «Flytt til i morgen» (egne, enkle hendelser). Indre skjerm: måneden til venstre og dagen du trykker på til høyre. | `git revert` på commiten |
| 1.12.2026 | Referat | Indre skjerm: opptakene til venstre og opptaket til høyre (NavigationSplitView). Mens et opptak går, kan du ikke bytte til et annet. | `git revert` på commiten |
| 1.12.2026 | Gjøreliste | Husarbeid-knappene i søylen som SF Symbols med systemets merke (i stedet for tegnede bilder). «Ny oppgave» uthevet nederst i søylen. Avhuking: sirkelen fylles med hake, suksess-haptikk, raden står 0,8 s før den forsvinner. Indre skjerm: oppgaven åpnes i et panel til høyre. | `git revert` på commiten |
| 1.12.2026 | Hjem | «Ny beskjed» uthevet nederst i søylen (Innstillinger øverst). | `git revert` på commiten |
| 1.12.2026 | Almanakk | «I dag» nederst i søylen sammen med Kalendere og «+». Valg-haptikk når du trykker på en dag. | `git revert` på commiten |
| 1.12.2026 | Referat | Under opptak følger transkripsjonen bunnen bare når du står nederst; ellers kommer knappen «Ny tekst ↓». | `git revert` på commiten |
