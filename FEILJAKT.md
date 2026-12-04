# Feiljakt – finne feil før Tor gjør det

Laget 4.12.2026 (Tor: «sett opp en rutinemessig gjennomgang for å lete etter bugs og fikse dem før jeg oppdager dem selv»).
Gjelder alle appene. Les denne før du leter etter feil, og når du bygger noe nytt – mønstrene under er de som har gitt Tor feil før.

## Feilene Tor har meldt (28.11–4.12.2026), sortert etter type
Kilde: historikken i ctx (`p-*-logg`). Hver type har et kodemønster som `feil-sjekk.py` leter etter.

| Type | Det Tor merket | Eksempler | Mønster i koden |
|---|---|---|---|
| **Hakker / henger** | «umulig å scrolle», «tastaturet hang», «henger» | Gjøreliste 4.12 (score regnet i sorteringen, ~7000 datoformatere), Brev 3.12 (hele søkeindeksen filtrert på hovedtråden for hvert tegn) | Tungt arbeid i `body`, i sortering eller per tastetrykk; `DateFormatter()` laget på nytt |
| **Treg lukking** | «Lagre tok for lang tid», «avkryssing tok 1–2 s», «varseltrykk tok 30 s» | Almanakk 2.12, Gjøreliste 3.12, Brev 3.12 | `await` nettkall før `dismiss()`; full oppdatering der én ting holdt |
| **Laster for lite / mangler** | Fakturaer som aldri dukket opp, lok som ikke ble funnet, tom liste ved start | Brev 2.12 (skjult innboks skjulte e-post som bare lå der – KRITISK), Jobb 29.11 (gammel lokparkering-side) | Filter som skjuler for mye; gammel hurtigbuffer; Supabase-kall uten sider (stopper stille ved 1000 rader) |
| **Laster for mye / unødig** | Spinner som flytter kalenderen, alt hentes på nytt | Almanakk 2.12 (sirkelen ved månedsnavnet), nettsiden (lastet ~250 kB historikk hver gang) | Henter hele tabeller/tekster som ikke vises; laster på nytt ved hver `onAppear` |
| **Knapp borte** | Send gjemt i «…», verktøylinja forsvant, søkefelt ikke synlig | Brev 4.12 (tastatur + Live Activity), Almanakk 29.11 (søk i samme navigasjon), Brev 29.11 | For mange knapper i verktøylinja; egen `NavigationStack` inne i en annen; knapp byttet ut med hjul |
| **Vises som ikke skal** | Outlook-historikk i e-posten, tomt felt under e-posten, forslag med feil dato | Brev 4.12 (to ganger) | Høyde målt feil; skjul-regler som ikke dekker alle avsendere |
| **Hopper / feil rad** | Lista hoppet ved arkivering, Kopi-feltet flyttet seg og appen krasjet | Brev 4.12, Brev 1.12 | `id: \.offset`, ustabil `id`, felt som flyttes når forslag dukker opp |
| **Husker feil** | Gammel e-post åpen etter flere timer, gammel e-post vist før den nye fra varsel | Brev 4.12 (to ganger) | Gjenoppretting uten tidsgrense; to samtidige navigasjoner |
| **Samtidighet** | Gamle e-poster fra 2012 i innboksen, «No body structure» | Brev 2.12 | To operasjoner på samme IMAP-tilkobling; to chatter som pusher samtidig |
| **Rå feiltekst** | «NSURLError -1005» med dump | Brev 4.12 | `error.localizedDescription`/HTTP-tekst rett til Tor – oversett til norsk, ett forsøk til ved nettfeil |
| **Dato/tid** | «I dag» var søndag, heldag kunne ikke bli klokkeslett, nattevakt som prikker | Jobb 28.11, Almanakk 30.11 og 1.12 | Tidssone, heldagsdatoer, hendelser over midnatt |

## Verktøyet: `.github/scripts/feil-sjekk.py`
```
python3 .github/scripts/feil-sjekk.py            # alle treff, gruppert etter type
python3 .github/scripts/feil-sjekk.py --nye      # bare det som er nytt siden grunnlinja (design/feil-grunnlinje.json)
python3 .github/scripts/feil-sjekk.py brev-ios   # én mappe
python3 .github/scripts/feil-sjekk.py --lagre    # ny grunnlinje (etter opprydding)
```
Sjekken stopper ingen bygg. Hvert treff er en **kandidat** som må vurderes – mange er ufarlige (f.eks. formatter i en funksjon som kjøres én gang).
Grunnlinja 4.12.2026: 284 treff, de fleste gamle formatere og faste pauser.

## Den faste feiljakten (planlagt oppgave «Feiljakt i appene», søndag kveld)
1. Hent repoet, kjør `feil-sjekk.py --nye` og se på nye treff først, så de verste gamle.
2. Les krasj og heng: `select app, plattform, versjon, opprettet from krasjrapporter where opprettet > now() - interval '7 days'`. Flere fra samme app/versjon = undersøk.
3. Se på mislykkede bygg siste uke (Actions-API-et) og på hva Tor har klaget på i ctx `p-*-logg` siste uke – finnes samme feil i de andre appene eller utgavene (iPhone/Mac/nett)?
4. Sjekk at ingen voksende tabell nærmer seg 1000 rader i et kall uten sider (`select count(*)` på tabellene i `VOKSER` i skriptet).
5. **Rett bare ekte feil**, små og trygge, én app per commit, med `git pull --rebase` rett før push (BYGG.md). Aldri design, menyer, navigasjon eller oppsett (CLAUDE.md). Rør ikke Vaner (egne regler, Elisabeths app) – foreslå i stedet.
6. Det som trenger Tors valg eller er stort: én liten oppgave i gjørelista (prosjekt `oppsett`, id `feil-…`), høyst 3 i uka.
7. Én datert linje i ctx `p-feiljakt`. Push-varsel bare når noe er rettet eller trenger Tor.

## Når du bygger noe nytt (alle app-chatter)
- Kjør `python3 .github/scripts/feil-sjekk.py --nye <app>` før push. Nye treff: rett dem eller forklar i commit-meldingen hvorfor de er greie.
- Lukk ark først, gjør nettarbeidet i bakgrunnen. Nettkall har tidsgrense (15–20 s).
- Lister fra Supabase: filter eller side for side. Aldri anta at du får alle radene.
- Har appen flere utgaver, rett feilen i alle (CLAUDE.md).
