# Almanakk – Tors kalenderapp for iPhone

Henter rett fra Google-kalenderne til kontoene som er logget inn (flere Google-kontoer er mulig). Bygges av GitHub Actions (`almanakk-ios.yml`) og sendes til TestFlight når noe i denne mappa endres på `main`.

## Innhold
- Månedsvisning med ukenummer, bånd for heldags- og flerdagshendelser, vær fra Yr og valg av hvor mange uker som vises.
- Kalendersett, hendelseskort, redigering med gjentakelse og invitasjoner, varsler.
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
