# Almanakk – Tors kalenderapp for iPhone

Henter rett fra Google-kalenderne til kontoene som er logget inn (flere Google-kontoer er mulig). Bygges av GitHub Actions (`almanakk-ios.yml`) og sendes til TestFlight når noe i denne mappa endres på `main`.

## Innhold
- Månedsvisning med ukenummer, bånd for heldags- og flerdagshendelser, vær fra Yr og valg av hvor mange uker som vises.
- Kalendersett, hendelseskort, redigering med gjentakelse og invitasjoner, varsler.
- **Søk** (fra 0.8): forstørrelsesglasset øverst. Søker i tittel, sted, notat og deltakere, fem år tilbake og to år fram, i kalenderne i settet som vises. Treff blant det som alt er hentet vises med en gang; resten kommer fra Google etter et øyeblikk. Kommende hendelser først, så «Tidligere».
- «Skjul bursdager»: skjuler hendelser med «bursdag» i navnet eller beskrivelsen.
- **Widgets** (fra 0.4):
  - Hjemskjermen: «Hendelsesliste» (liten, middels og stor). Velg kalendersett («Som i appen», «Alle kalendere» eller et sett) og om været skal vises.
  - Låseskjermen: «Neste hendelse» (rektangel, linje og rund med dato).
  - Widgetene viser det appen sist hentet. Dataene deles i nøkkelringen (`58JTXHRBED.no.sparhell.almanakk.shared`), ikke App Group – App Groups kan ikke slås på fra skyen med nøkkelen vi har. Åpne appen for å oppdatere.

## Mapper
| Mappe | Innhold |
|---|---|
| `Almanakk/` | Appen |
| `AlmanakkWidgets/` | Widgetene (bundle `no.sparhell.almanakk.widgets`) |
| `Shared/` | Data som deles mellom app og widgets |

Bundle-ID-er: `no.sparhell.almanakk` og `no.sparhell.almanakk.widgets`. Google-innloggingen bruker foreløpig Brevs OAuth-klient (Google Cloud-prosjektet brev-516113).

## Uten nett (0.8.3)
- Kalenderne og alle hendelser som er hentet, lagres på telefonen (`almanakk-cache.json`) og vises med en gang appen åpnes, også uten nett.
- Når nettet er der, erstattes det lagrede for hver kalender og periode som hentes på nytt (slettede hendelser forsvinner). Dra ned for å oppdatere tømmer ikke kalenderen først.
- Kalendere fra kontoer som er fjernet, ryddes bort.

## Kø uten nett (0.8.4)
- Nye, endrede og slettede hendelser uten nett vises (eller forsvinner) med en gang og legges i en kø på telefonen (`almanakk-ko.json`).
- Køen sendes til Google i rekkefølge når nettet er tilbake, når kalenderen hentes og før neste endring. Endringer i serier («denne», «denne og senere», «alle») gjøres når køen sendes.
- Sletter du en hendelse du laget uten nett, før den er sendt, tas den bare ut av køen.

## Tidslinje, varsel per hendelse og «Bli med» (0.9, 2.12.2026)
- **Tidslinje:** knappen i dagsvisningen (arket og panelet på den indre skjermen) bytter mellom liste og en dag med timer, som i Kalender. Heldagshendelser står øverst, hendelser som overlapper deler bredden, og en rød strek viser klokka i dag. Valget huskes.
- **Varsel per hendelse:** «Varsel» i redigeringen: Standard (innstillingen i appen), Ingen, eller 0 min–2 dager før. Lagres i Google som påminnelse (`reminders`), og de lokale varslene følger det.
- **Bli med:** Teams-, Meet-, Zoom- og Webex-lenker (fra Googles videomøte, sted eller notater) gir en knapp øverst i hendelseskortet.
- Kalendermodulen deles med Brev. Disse tre er foreløpig bare i Almanakk.
