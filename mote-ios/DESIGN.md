# Design – Møter

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** indigo (`AccentColor`, #4F46E5 lys / #7E7AFF mørk). Ingen andre apper bruker indigo.

## Bestilt av Tor 1.12.2026 – bygget 1.12.2026 (0.1)
Appen samler sakspapirene til alle møtene til Tor, gjør dem lettleste på mobilen og hjelper ham å ta stilling på forhånd.

- **Faner** (`TabView`, `.sidebarAdaptable`): Møter · Ta stilling · Spør · Søk (`Tab(role: .search)`). Maks 4 + søk.
- **Møter:** `NavigationSplitView` – møtelista til venstre (se «Endret 2.12.2026» under), møtet til høyre på den indre skjermen. «Nytt møte» er lag-ny-knappen nederst i søylen (prominent). Filter per organ og «Logg ut» i menyen øverst.
- **Møtet:** tid/sted, «Ta stilling: X av Y gjenstår», varsel om nye/endrede saker, sammendrag, saksliste, mine notater, dokumenter. «Spør Claude» og «Legg til dokument» nederst i søylen. «Mer»-menyen øverst: lag sammendrag på nytt, ferdig forberedt, åpne kilden.
- **Sakslista:** sveip fra venstre = For (fullt sveip), fra høyre = Mot / Usikker. Langt trykk gir alle standpunkt + merk lest/ulest. Ikon viser standpunkt; stiplet sirkel = ikke tatt stilling. Merker «Ny», «Endret», «Trukket» til saken er lest.
- **Saken:** «Nytt siden sist» øverst (endringer fra tilleggspapirer), «Kort fortalt» (KI), forslag til vedtak, vedtak, mitt standpunkt (meny) + «Hjelp meg ta stilling», mine notater, saksframstillingen (avkortet med «Les hele saken»), dokumenter til saken. «Spør om saken» nederst i søylen.
- **Notater** lagres av seg selv (etter 1 sekund), ingen lagre-knapp – trykk rett i feltet.
- **Originaldokumenter** åpnes i Kvikkvisning (lagret fil) eller i nettleseren (Gmail/Drive for historikken).
- **Import:** «Del» → «Møter» fra Mail/Filer åpner et ark der Tor velger møtet eller lar Claude finne det.
- **Sletting av dokument:** sveip → angre-boble nederst i 6 sekunder.
- **Ikon:** to ark med linjer og en grønn hake på indigo.

## Endret 2.12.2026 (0.2, bestilt av Tor)
- **Møtelista:** datoen står tydelig til venstre i hver rad (ukedag over dagnummer, som i Kalender; i dag i indigo), klokkeslett etter organet.
  «Kommende» (standard): «Nylig» (siste 14 dager) øverst, så alle kommende møter gruppert per måned. Nederst «Tidligere møter (N)».
  «Tidligere»: hele historikken per måned, nyeste først, med «Kommende møter» øverst. Byttes også i «Vis»-menyen.
- **Ta stilling rett i sakslista:** trykk på ikonet til venstre i en vedtakssak (stiplet sirkel eller standpunktet) → meny med standpunktene og «Fjern standpunkt». Resten av raden åpner saken. Sveip og langt trykk virker som før.
- **Notatfelt:** «Ferdig» over tastaturet tar ned tastaturet (møtet og saken).

## Endret 2.12.2026 (0.3, bestilt av Tor)
- **Møtefilteret** er delt i hovedkategorier: NLF og Osloforeningen · LO · SV (· Annet). Hver har «Alt i …» øverst og organene under. Valgt filter vises under tittelen.
- **Forrige møte i samme organ** vises som egen post i møtet (over sakslista), med sammendraget og lenke til møtet.
- **Sakslista etter møtet:** grønn hake = vedtatt, og under tittelen en kort oppsummering av hva som skjedde (fra referatet/protokollen). I saken: «Vedtak» med grønn hake og «Fra referatet».
- **Lasting:** «Henter sakslista …» mens den lastes, i stedet for «Ingen saksliste ennå».
- **Dokumenter** som ikke kan hentes, åpner e-posten i stedet, ellers kommer en melding.

## Mac-appen (2.12.2026, Tor)
- `mote-mac` bruker de samme skjermene som iPhone-appen. Endrer du iPhone-appen, endres Mac-appen også.
- Bruk `.oppe` / `.nede` fra `Plattform.swift` for verktøylinja (gir `.topBarTrailing` / `.bottomBar` på iPhone).

## Skann papir (2.12.2026, 0.5, bestilt av Tor)
- «Legg til dokument» i verktøylinja er en meny: «Skann papir» (systemets dokumentskanner, som i Notater) og «Velg fil».
- I møtet og saken: egen rad «Skann papir med kameraet» under «Legg til dokument»/«Legg til vedlegg».
- Skanningen blir en PDF, og teksten leses av på telefonen (Vision) før opplasting.

## Opptak og referat (2.12.2026, 0.7 – Tor: «slå sammen Referat inn i Møter, alt i ett»)
- **Møtet** har en egen rad «Ta opp møtet» / «Opptak (mm:ss)» / «Opptak pågår» over sakslista. Den åpner opptaksskjermen for møtet.
- **Opptaksskjermen** (`OpptakView`): klokke og status øverst, «Hvem snakker» (talerknapper, «Legg til», langt trykk = fjern), notatfelt («Notat til det som sies nå …», får tidspunktet), «Vi er her – velg saken møtet er på», referatet, transkripsjonen og andre opptak.
- **Søylen:** «Stopp» øverst og krever bekreftelse (aldri der tommelen hviler). «Ta opp»/«Fortsett opptak» (rød, prominent) nederst; under opptak er «Notat» nederst. «Mer» øverst: taletjeneste, OpenAI-nøkkel, lag referat, del, nytt opptak.
- **I saken:** under opptak av møtet står «Vi er her» nederst i søylen (sammen med «Spør om saken»).
- **Møtelista:** egen rad «Opptak uten møte» nederst, for opptak som ikke hører til et møte.
- **Taletjeneste** velges i «Mer»: Apple (på enheten, gratis), Gemini (nøkkelen deles med Referat via referat_settings) eller OpenAI (nøkkel i nøkkelringen). En tjeneste som gjenkjenner talere kan legges til senere.
- **Lagring:** opptakene ligger i `referat_sessions` (samme format som Referat-appen og Møter-artefakten i Claude), med `mote_id` og `talere`. Referatet lages med Gemini.

## Mac: sakslista i menyen (Tor 2.12.2026)
Når et møte åpnes på Mac, blir sakslista menyen til venstre (med «Alle møter» / ⌘[ tilbake øverst). Klikk på en sak åpner saken med alle detaljer til høyre. «Om møtet» øverst viser møteinfo, forrige møte, notater og dokumenter. Opptak og referat står rett under saken de hører til. iPhone er som før.

Tor 2.12.2026 (samme dag): dette er nå ett av to valg. Det andre, og standard, er at saken folder seg ut i sakslista med alle bitene under tittelen (kort fortalt, forslag, vedtak, referat, standpunkt, opptak, notater, saksframstilling, dokumenter). Valget gjøres per møte med «Visning» i verktøylinja, og standarden står i Innstillinger (⌘,). På Mac åpnes opptak og «Åpne saken» i et eget ark over møtet.

## Program med tider (Tor 2.12.2026)
Når møtet har et program med klokkeslett, står det over sakslista som egne seksjoner per dag, med klokkeslettet til venstre (som i Kalender), pauser og måltider i grått, og «Nå» på punktet som pågår. Trykk på et punkt åpner saken. Programmet vises til møtet er over; sakslista står alltid under.

- **Tidsplan i sakslista (Tor 3.12.2026):** Ikke to lister. Tidene fra programmet flettes inn i sakslista, én seksjon per dag (Dag 1 · onsdag 2. desember · start 09:00), med pauser/måltider som grå rader og «Nå»-merke på det som pågår.
- **Utsatte saker (Tor 3.12.2026):** Saken finnes i begge møtene. «Sakens gang» står rett under «Kort fortalt», dokumentene fra de andre møtene under sakens egne dokumenter, gruppert per møte.
- **Prøveordning på Mac (Tor 3.12.2026):** Tre nye møtedesign (A Tidslinje, B Kalenderdag, C Nå-fokus) ved siden av den klassiske lista, valgt i sidemenyen. De bryter med kort-/fargereglene etter avtale med Tor. Ikke bygg dem på iPhone eller i artefakten før Tor har valgt.
- **Mac: to kolonner (Tor 3.12.2026):** Ingen egen fane-kolonne. Møter / Ta stilling / Spør / Søk er en segmentert knapperad midt i verktøylinja, møtelista til venstre og innholdet til høyre. iPhone beholder fanene nederst. Artefakten på stor skjerm gjør det samme.
- **Endre programmet:** Program og saker endres i arket «Program og saker» (Mer-menyen og høyreklikk/langt trykk på en sak). Strøkne saker står igjen med strek over.
