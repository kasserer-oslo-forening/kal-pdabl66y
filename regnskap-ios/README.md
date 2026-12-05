# Regnskap (iPhone)

Foreningens Fiken («Lokomotivpersonalets Forening Oslo») på iPhone, startet 4.12.2026. Bundle-ID `no.sparhell.regnskap`, workflow `regnskap-ios.yml`, TestFlight.

## Hvordan den henter og skriver
- **Lesing:** RPC-en `public.regnskap_data()` i Supabase (krever Tors innlogging, `is_owner()`). Den leser kopiene i skjemaet `fiken`, som hentes fra Fiken-API-et hver time (`fiken.start()`/`fiken.les()` med pg_cron, gratis). Fakturahistorikk (6 år, med linjer), kontakter og kontoplan hentes én gang i døgnet, ett kall om gangen via `fiken.ko` (Fiken svarer 429 ved mange samtidige kall).
- **Mønstre:** visningen `fiken.monstre` (vanlig konto, MVA, tekst og beløp per leverandør). Selve gjenkjenningen skjer på telefonen i `Monster.swift`: tekst fra PDF (PDFKit), bilder (Apples tekstgjenkjenning) og EHF (XML), org.nr. og navn mot leverandørene, beløp, datoer, KID og fakturanummer. Ingen KI-kreditter.
- **Skriving:** Edge-funksjonen `regnskap` (kilden ligger i `supabase/index.ts` her – deploy med Supabase-koblingen, den bygges ikke av workflowen). Fiken-nøkkelen ligger i Vault (`fiken_api_token`, lest med `fiken.token()`).
  - `bokfor_kjop` – bokfører kjøpet med bilaget som vedlegg, og tar bilaget ut av Fiken-innboksen.
  - `lag_faktura` – utkast + «Opprett faktura» (ikke sendt). `send_faktura` – sender.
  - `send_til_innboks` – e-postvedlegg (fra `innsamling.vedlegg`) til Fiken-innboksen. Merkes i `public.regnskap_sendt`.
  - `ny_kontakt`, `dokument`, `vedlegg`, `oppdater`.
- **Gjøremål:** `tasks` med `p = 'oko'`, avkrysning med `brev_fullfor_oppgave` (samme poeng som Brev/Gjøreliste).

## Banklinjer og Superføring (0.2, fra 4.12.2026)
Fiken-API-et har ikke banklinjene og kan ikke kvittere dem ut. Tor valgte 4.12.2026 å bruke Fikens egne nettside-kall (`fiken.no/data/…`) med hans vanlige Fiken-innlogging, lagret på telefonen (WKWebView, informasjonskapsel – aldri i Supabase eller koden). `FikenWeb.swift` gjør kallene. Kallene ble kartlagt mens Tor gjorde to superføringer; beskrivelsen ligger i ctx `dok-fiken-web` i Supabase (ikke her, repoet er offentlig).
- **Bank-fanen:** banklinjer som ikke er ført, per bankkonto, med Fikens forslag (allerede registrert kjøp, bilag i innboksen, betaling av kjøp).
- **Legg til** (koble til registrert kjøp) og **Registrer kjøp** fra bilag (kvittering/kontant, kostnadskonto, tekst), eller **Lagre som utkast**. Viderefakturering (f.eks. til forbundet) som avkrysning.
- **Bilagssøk:** Fikens eget søk på beløp, dato og tekst, eget søkefelt, og vedlegg i kasserer-e-posten med samme beløp («Hent» sender dem til Fiken-innboksen).
- Begrensninger 0.2: bare kjøp uten MVA (`KJØP_INGEN_MVABEHANDLING`), kvittering/kontant (ikke leverandørfaktura med forfall), betaling av registrerte kjøp føres i Fiken. Google-innlogging virker ikke inne i apper – logg inn med e-post og passord.
- Ulempe: uoffisielt. Endrer Fiken nettsiden, kan Bank-fanen slutte å virke til den er rettet.

Status og historikk: ctx `p-regnskap` i Supabase.

## Kontingent til klubbene (0.4)
- Appen leser månedsarkene («Kontingentutbetaling <måned>») på den delte disken «Kontingentutbetaling». Logg inn med Google (kasserer-kontoen) på kontingentsiden; appen ber bare om lesetilgang til Disk, og innloggingen ligger i nøkkelringen på telefonen.
- Kontrollen sjekker grunnbeløp × medlemmer × faktor, fordelingsnøkkelen (<50 → 2, <90 → 1,25, <125 → 1, ellers 0,75), summene i arket, at banklinjene har samme beløp som arket, og at Fikens navn på linjen stemmer med klubben i bankteksten.
- «Registrer» laster arket som PDF opp i Fiken-innboksen (én kopi per klubb, Edge-handlingen `last_opp`), og fører hver klubb som kontantkjøp på kontoen klubben pleier å bli ført på (7450–7457), betalt fra banklinjen.

## Kurs og viderefakturering (0.5)
- Kursene hentes fra Nettside Kalender. Det krever Google-innlogging med kasserer-kontoen og lesetilgang til kalenderen; har du logget inn i 0.4, må du logge inn på nytt én gang.
- Kostnadene er kjøp på konto 6864 (RPC `regnskap_kurs`). De knyttes til nærmeste kurs: fra 10 dager før til 45 dager etter, og til samme kurstype hvis teksten sier det.
- «Klar til faktura» er Fikens liste over kjøp lagt til viderefakturering (`faktura/viderefakturering/oversiktOverViderefakturering`).
- Kontrollen ser etter:
  - lønnskurs med snacks, lunsj, middag og hotell;
  - listekurs med snacks, lunsj og middag per kursdag, og hotell;
  - kostnader som ikke er lagt til viderefakturering;
  - kursposter som går til noen andre enn lokomotivforeninger og -forbundet.
- «Lag faktura» bruker samme vei som Fiken:
  1. Nytt fakturautkast.
  2. «Legg til viderefakturerbart» på konto 3291.
  3. Fakturatekst og linjetekster.
  4. Opprett.
  Edge-handlingen `finn_faktura` finner nummeret.
- «Send test til meg» er Fikens forhåndsvisning. «Send» bruker API-et (`send_faktura`, EHF eller e-post).

## Oversikt: ubetalte fakturaer og regninger (0.8)
- `regnskap_data().utestaende` kommer fra `fiken.utestaende_json()`: restbeløp (`outstandingBalance`), KID, kundens e-post, når fakturaen er sendt, linjer, PDF-en og hvordan kunden har betalt før.
- «Kanskje betalt»: appen ser etter en banklinje i Superføring (kontoen som er valgt der) med samme beløp etter fakturadatoen, og vekter samme KID, samme navn og Fikens eget forslag. Det samme for registrerte kjøp som ikke er betalt.
- Påminnelse: Edge-handlingen `send_faktura` med `metode: "email"` og en melding (fakturaen sendes på nytt med PDF). «Send test til meg» bruker Fikens forhåndsvisning (`faktura/{nr}?cmd=sendForhandsvisningAvForretningsdokument`) og regnes ikke som sendt.
- Kreditering: Edge-handlingen `krediter` (`creditNotes/full` i Fiken-API-et), bare etter bekreftelse.

## Bilag som mangler: e-post og meldinger (0.9)
- Appen lagrer utbetalinger uten bilag i `public.regnskap_mangler` (RPC `regnskap_mangler_lagre`, per bankkonto) når Superføring har hentet Fikens forslag.
- E-post: Edge-funksjonen `regnskap-mottak` (kilde `supabase/mottak/index.ts`) søker i HELE kasserer-postkassen med Gmail-søk over IMAP (`/epost-sok`, beløpet i flere skrivemåter, ±150 dager, og avsenderens navn) – Gmail søker også i PDF-innhold. `/epost-fil` og `/epost-til-fiken` henter vedlegget. Innloggingen er den samme som Brev/innsamleren bruker (`brev_push_kontoer` + Vault). Svarer ikke Gmail, brukes kopien i `innsamling` (RPC `regnskap_bilagsok`, fra november).
- Meldinger: den daglige gjennomgangen (config `instruks-innboks`, «Bilag som mangler») leter i Beeper/Signal i foreningschattene og i samtalen med den linja gjelder, og lagrer funnet i `public.regnskap_meldingsbilag` (uten fil). Tor lagrer bildet fra chatten i Bilder og velger det i appen («Velg bildet fra Bilder»), som laster det opp til Fiken-innboksen. Funn med fil (opplastet med nøkkelen `regnskap_mottak`) hentes med `/fil` og `/til-fiken`.
