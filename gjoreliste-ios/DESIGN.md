# Design – Gjøreliste

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** grønn (`accent`, mørk skogsgrønn). **Nettsiden `gjoreliste/` skal alltid være lik appen** i funksjon og design.

## Hva appen er for (Tor 30.11.2026)
- Gjøreliste skal være **leken og gamified**. Hovedpoenget er at Tor ser hvor mye han har fått gjort, og at **det store tallet går opp**. Det motiverer ham.
- Den skal være **hyggelig å åpne, ikke stressende**. Ingen store røde tall, ingen skremmende lister over alt som ikke er gjort.

## Vedtatt
- **Brikkene under poengtallet** (dager på rad, gjort, ukas beste) står alltid på én lav linje og ruller sideveis – aldri stablet (Tor 1.12.2026).
- **Toppen (Tor 30.11 kl. 22:48):** Variant **A «Poengtavla»** er standard: hilsen, stort poengtall, «+N» som spretter opp ved avkryssing, tykk fremdriftsstripe, brikker for streak, antall gjort og rekord. Variant **B «Dagens strekning»** (tog som kjører mot dagsmålet, stasjon hver 25. poeng) skal kunne velges i Innstillinger. Når dagsmålet nås, blir toppen grønn med konfetti i begge variantene («alt etter målet er bonus»). Utkastene ligger i design-rapporten. Ikke gjør toppen mindre, og ikke slå den sammen med tittelen.
- **Radene viser bonuspoengene (+25), ikke 1–5-tallet** (Tor 1.12.2026: det mest dopaminvennlige). Viktighet 4–5 har fylt grønn kapsel, resten lys grønn. Trykk på kapselen for å endre viktigheten. Ingen rødt eller oransje.
- Gjøremål og husarbeid kan vises i hver sin liste eller samlet (innstilling `tody_samlet`). **Standard er hver sin seksjon på samme skjerm**: gjøremålene først, så husarbeid fra Tody under. Husarbeid må aldri fortrenge viktige gjøremål som e-poster som skal besvares. Husarbeid gir poeng til det store tallet.
- Husarbeid-knappene (oppvask, klesvask, søppel) ligger i verktøylinja og havner i søylen på Duo. De skal være SF Symbols med systemets `.badge()`, ikke bilder tegnet med `UIGraphicsImageRenderer`.
- «Ny oppgave» er uthevet nederst i søylen.
- Å huke av: sirkelen fylles med farge og gir suksesshaptikk, raden blir stående ca. ett sekund, så klapper den sammen. Angre i 6 sekunder.
- Indre skjerm: sidepanel med lister (I dag, Husarbeid, Venter på, Senere, prosjekter), som Påminnelser.

## Ikke gjør
- Ikke vis rødt, «forsinket i X dager» eller andre ting som lager dårlig samvittighet.
- Ikke fjern poengtallet eller gjør det mindre fremtredende uten Tors OK.

## Bygget 1.12.2026
- **Kompakt liste (Tor 1.12.2026, forslag A):** oppgavene i litt mindre skrift (`.subheadline`) og maks to linjer. Ingen fast tekstfelt i lista: «Ny oppgave» nederst i søylen åpner et lite ark (Retur = legg til, «Neste», «Gjort med en gang»). Toppen skal ikke endres.
- **Innstillingen «Første oppgave stor»** (`forste_stor`, forslag C): den viktigste står øverst under «Neste» med hele teksten i `.headline`.
- **Indre skjerm:** `NavigationSplitView` med tre kolonner som Påminnelser – sidepanel med poengtoppen og listene (I dag, Gjøremål, Husarbeid, Senere i dag, I morgen, Senere, Gjort i dag, prosjekter med antall), oppgavene i midten med kilde og frist på radene og 5 flere før «Vis 5 til», oppgaven til høyre. Dra en oppgave til en liste i sidepanelet: I morgen/Senere utsetter, I dag/Gjøremål henter tilbake, Gjort huker av, et prosjekt flytter den. Tre kolonner bryter «partall kolonner»-regelen, men er bestilt av Tor. Nettsiden har det samme i et bredt vindu (≥ 1100 px).

## Mac (Tor 2.12.2026)
Mac-appen (`gjoreliste-mac/`) har samme designspråk tilpasset Mac: tre kolonner som Påminnelser (poengtoppen uendret og listene i sidepanelet | oppgavene | oppgaven), viktighet som «+poeng»-pille til høyre, høyreklikk-meny, sveip på styreflaten (venstre stryker, høyre i morgen), husarbeid-kjedene i verktøylinja, angre-boble nederst, menyer og hurtigtaster, innstillinger i ⌘,. Nye funksjoner på iPhone og nettsiden skal også inn på Mac.

## Spill og eksperimenter (Tor 3.12.2026)
Tor vil ha mer dopamin og teste hva som virker. Hver spillfunksjon er et eksperiment med tommel opp/ned (`Spill.swift`, `SpillViews.swift`, tabellen `spill_logg`), likt på iPhone, Mac og nettsiden:
- **Dagsmål «mer ut enn inn»:** det som kom inn i dag + 5 (8–20 oppgaver), gjort og strøket teller likt. Toppen er uendret i oppsett: stort poengtall og «poeng i dag», men linja under og stripa viser «N oppgaver til dagsmålet». Av = 100 poeng som før.
- **Ajour-dato** som brikke (🎯 «Ajour 21. des»), ut fra de siste sju dagene. Aldri det totale antallet åpne.
- **Gull ×3** (ca. 12 %) og **kombo** (3+ oppgaver med under 10 min mellom: +5 til +20) som bonus i angre-boblen. Bonusen lagres som en `wins`-rad (`spill-…`) og fjernes ved angre. I Auto er de på ca. 7 av 10 dager (fast per dag), så dager med og uten kan sammenlignes.
- **Sorteringsrunde:** kort for kort, 20 om gangen: Stryk til venstre, I morgen i midten, Behold til høyre (sveip eller piltaster). Knappen i verktøylinja/søylen har merke med antallet i runden (maks 20), aldri hele bunken.
- **Spørsmålsboblen** står der angre-boblen står (aldri samtidig), med 👍/👎, i 10 sekunder. Maks én gang per eksperiment per dag og tre om dagen.
- Innstillinger → «Spill og eksperimenter»: Auto/På/Av per eksperiment, med 👍/👎, «fortsatte innen 10 min» mot vanlig, og snitt på dager med/uten.
- **Widget «Dagsmålet»** (Tor 3.12.2026): låseskjerm rund (ring med antall unna), låseskjerm rektangel («9 av 14 unna», stripe, 🎯 ajour) og liten på hjemskjermen.
- **Kombo-nedtelling i Dynamic Island** (Live Activity): starter etter to oppgaver med under 10 minutter mellom, viser ×k og nedtelling til komboen ryker, og hva neste gir. Ingen varsler.
- **Brev** har poeng i samme system (Brev iOS 0.59 / Mac 0.24, se `brev-ios/README.md`): svar på e-post (`brev-svar-…`) teller som unna i dagsmålet her; arkiv og tom innboks er bare bonuspoeng.
- **Merke på ikonet** (Tor 5.12.2026): systemets røde merke på app-ikonet (iPhone) og i Dock (Mac) viser hvor mange oppgaver som er igjen **til dagsmålet** – aldri hele bunken – og forsvinner når målet er nådd. Nettsiden viser det samme som «(N) Gjøreliste» i fanen. Eget eksperiment (`merke`) med Auto/På/Av og 👍/👎; åpning av appen mens tallet står logges som «utløst», så «fortsatte» måler om det fikk ham i gang. Ingen varsler eller lyder.
- **Flagget for sorteringsrunden er `tasks.sorteres`**, ikke `needs_triage` (som er Claudes triage av det Tor skriver inn).

## Prioritet i stedet for viktighet 1–5 (Tor 3.12.2026)
- Bare tre nivåer: **Hevet** (↑), **Normal** og **Dempet** (↓). I oppgaven: to knapper, «↑ Hev» og «↓ Demp», ett trykk; trykk på den valgte igjen for normal. I raden: poengkapselen (fylt grønn når hevet), trykk for Hev/Demp. Langt trykk / høyreklikk: Hev og Demp. Mac: ⌥⌘↑ og ⌥⌘↓.
- Lagres i `tasks.imp`: dempet 1, normal 3, hevet 5 (gir 10, 30 eller 50 poeng i scoren). Gamle 2 og 4 er gjort om til 1 og 5.
- «Vis hvorfor»: hele teksten kan trykkes/klikkes, ikke bare pila.

## Nettbrettmodus – bare nettsiden (Tor 3.12.2026)
Tor bestilte en egen visning **bare for nettsiden** (`gjoreliste/`), til nettbrettet (Android, Chrome, liggende) som står foran ham. Unntak fra «nettside og app skal være like»: Tor ba uttrykkelig om at den bare skal finnes på nettsiden. Valgt: skisse **A «Kortvegg»** (design-canvas claude.ai/artifact/36JHLmM3uLqPQy4JtaxKMb).
- Stor grønn knapp «Nettbrettmodus» til høyre i fanelinja (skjult under 700 px). Valget huskes i nettleseren (`localStorage gl-nb`). «Vanlig visning» går tilbake.
- Venstre: poengtoppen (større tall, samme innhold), neste møte, de tre øverste husarbeidene som store knapper (trykk = gjort).
- Høyre: «I dag» med «Ny oppgave» (og «Sorter nye» når runden er aktiv), seks store kort i rutenett (to kolonner under 1000 px): hvor (Ved PC-en / På telefonen / Hjemme / E-post / Melding), tittel i maks tre linjer, poengkapselen og en stor sirkel å huke av. «Vis 6 til».
- Trykk på kortet åpner oppgaven i et ark over kortene (samme innhold som ellers). Ingen rødt.

## Forslag fra Claude – prøveprosjekt (Tor 3.12.2026)
Kolonnen `tasks.forslag` (liste) holder Claudes forslag til neste steg i en oppgave: legge en sak inn i et dokument, et e-postutkast, osv. Vises som «Forslag fra Claude» i oppgaven (grønn ramme, utkastet i en boks) med **Godkjenn/Avvis**. E-postforslag har **«Åpne som e-post»** (mailto) – Tor sender selv; Claude sender aldri. Godkjente dokumentforslag gjør Claude i neste kjøring (`config instruks-forslag`). Nettbrettkortene har merket «Forslag».
**Mangler i iPhone- og Mac-appen** (bevisst, prøveprosjekt på nettsiden først). Virker det, skal det inn der også.
Nettbrettmodus: oppgaven åpnes i et stort ark i nettbrettstil (stor tittel og tekst, store knapper Gjort / I morgen / Stryk / Hev / Demp, forslagene, «Flere valg» viser resten).
