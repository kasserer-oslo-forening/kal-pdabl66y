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

## Banklinjer og Superføring (neste steg)
Fiken-API-et har ikke banklinjene og kan ikke kvittere dem ut. Tor valgte 4.12.2026 å bruke Fikens egne nettside-kall med hans innlogging i appen for banklinjer og Superføring (ikke utfylling av HTML). Ulempe: uoffisielt, kan slutte å virke når Fiken endrer nettsiden. Første steg: se hvilke kall fiken.no gjør når Tor gjør én superføring i den innebygde nettleseren.

Status og historikk: ctx `p-regnskap` i Supabase.
