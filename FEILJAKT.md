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

## Slik er feiljakten bygget opp (Tor 4.12.2026: «ikke sjekk gammel kode om og om igjen»)
Tre lag. De to første er gratis; Claude-kvoten brukes bare der det trengs vurdering, og bare på det som er nytt.

1. **Når koden skrives (gratis – chatten har alt oppe):** app-chatten kjører `feil-sjekk.py --nye <app>` og går gjennom sin egen diff mot sjekklista under før push. Billigste sted å fange en feil.
2. **Vakta i databasen (gratis, hver natt 05:33):** `feiljakt_vakt()` (pg_cron `feiljakt-vakt`) finner det ingen ser i koden og skriver det i tabellen `feiljakt_funn`:
   tabeller som nærmer seg 1000-radersgrensen, databasen som vokser mot 500 MB (gratisplanen blir skrivebeskyttet da – størrelsen logges per dag i `feiljakt_storrelse`),
   databasejobber som feiler eller har stoppet, nye krasj/heng-rapporter, banksynk som feiler. Den rydder også loggen over databasejobber (vokste ~5000 rader i døgnet).
3. **Claude-gjennomgang (planlagt oppgave «Feiljakt i appene», onsdag og søndag kveld):** starter med en billig sjekk og avslutter med en gang hvis ingenting er nytt.
   Ellers leser den **bare det som er endret siden sist** – `git diff <siste gjennomgåtte commit>..HEAD` (lagret i `feiljakt_status` id `kode`) og Edge-funksjoner med ny versjon (id `edge`) –
   pluss nye rader i `feiljakt_funn` og hva Tor har klaget på. Kostnaden følger mengden ny kode, ikke størrelsen på hele kodebasen.

### Feilregisteret (Tor 4.12.2026)
Alle feil som blir funnet – av vakta, feiljakten, app-chattene eller Tor – får én rad i Supabase-tabellen `feiljakt_funn`
(app, kategori, alvor, hva som var galt, hva som ble gjort + commit). Det er oversikten over alt som er funnet og tettet,
og grunnlaget for bedre skript og filtre senere: går en kategori igjen, lag et nytt mønster i `feil-sjekk.py`.
**App-chatter:** når du retter en feil Tor har meldt, legg den i registeret også (kilde `tor`).
Gammel kode (før 4.12.2026) leses ikke av de faste kjøringene. Den er delt i fem omtrent like store grupper (~700 kB kode hver) i `feiljakt_status` id `gammel`:
1) brev-ios · 2) jobb-ios, jobb-android, felles · 3) brev-mac, gjoreliste-ios/-mac, gjoreliste, referat · 4) mote-ios/-mac/-web, budsjett-ios/-mac, regnskap-ios · 5) supabase/functions, motelogg-ios, almanakk-ios/-mac, hjem-ios/-mac, hjem, hjem-android.
Tor starter den planlagte oppgaven «Feiljakt – gammel kode (neste gruppe)» selv når han har kvote til overs (eller skriver «kjør feiljakt gammel kode» i en chat). Vakta legger en påminnelse i gjørelista hver lørdag til alle fem er ferdige.
Hver kjøring avslutter med en rapport (én linje per feil) i chatten «Feiljakt i appene» og et push-varsel når noe er funnet.

### Hva gjennomgangen ser etter
- Mønstrene i tabellen over (`feil-sjekk.py --siden <commit>`).
- I selve diffen, også det skriptet ikke kan se: logikkfeil, feil i kø/synk uten nett, data som kan gå tapt, dobbeltsending, tidssone/dato, ting som ikke er bygget i alle utgavene (iPhone/Mac/nett), sikkerhet (nøkler i koden, tabeller uten RLS, Edge-funksjoner uten tilgangssjekk), og om en feil Tor har meldt finnes i andre apper også.
- Om en retting faktisk holdt: klager Tor på det samme igjen, er det en tilbakefallsfeil – merk den høyt.

### Regler for gjennomgangen
- Rett bare ekte feil som er små og trygge, én app per commit, øk versjonen, `git pull --rebase` rett før push, følg BYGG.md. Aldri design, menyer, navigasjon eller oppsett (CLAUDE.md). Ikke rør Vaner eller Elisabeths data – foreslå heller.
- Det som trenger Tor eller er stort: én liten oppgave i gjørelista (id `feil-…`, prosjekt `oppsett`), høyst 3 i uka. Sett funnet til `sett` i `feiljakt_funn` med notat.
- Store differ: les etter risiko (nett, lagring/kø, sletting, synk, lister, innlogging), høyst ca. 4000 linjer; noter resten i ctx `p-feiljakt` til neste gang.
- Avslutt med å lagre ny `kode`-commit og `edge`-versjoner i `feiljakt_status`, og én datert linje i `p-feiljakt-logg`.

### Sjekkliste før push (alle app-chatter)
- [ ] Lukkes ark/kort før nettkallet er ferdig? Har nettkallene tidsgrense?
- [ ] Hentes lister fra Supabase med filter eller side for side?
- [ ] Gjøres noe tungt (formatering, sortering, filtrering) per rad eller per tastetrykk på hovedtråden?
- [ ] Har lister stabile ID-er (ikke `\.offset`)?
- [ ] Vises knappene fortsatt med tastatur oppe, i smalt vindu og på den indre skjermen?
- [ ] Er endringen gjort i alle utgavene av appen?

## Når du bygger noe nytt (alle app-chatter)
- Kjør `python3 .github/scripts/feil-sjekk.py --nye <app>` før push. Nye treff: rett dem eller forklar i commit-meldingen hvorfor de er greie.
- Lukk ark først, gjør nettarbeidet i bakgrunnen. Nettkall har tidsgrense (15–20 s).
- Lister fra Supabase: filter eller side for side. Aldri anta at du får alle radene.
- Har appen flere utgaver, rett feilen i alle (CLAUDE.md).
