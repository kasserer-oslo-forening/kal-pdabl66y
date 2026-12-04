# Design – Regnskap

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** blågrønn (petrol), egen farge blant appene. Ikonet er et kassebok-ark uten tekst.

## Valgt av Tor (4.12.2026)
- Navn **Regnskap**, bundle-ID `no.sparhell.regnskap`. Bare iPhone.
- Appen skal virke så likt Fiken som mulig, men være bedre på mobil og på mønstergjenkjenning.
- **Ingenting går inn i regnskapet uten at Tor trykker.** Bokfør, Lag faktura og Send krever bekreftelse (`confirmationDialog`) og ligger øverst (bekreft-plassen), ikke der tommelen hviler.
- Tor skal kunne fullføre fra appen uten å åpne Fiken etterpå. Banklinjer og Superføring er et må (kommer i neste versjon, via Fikens egne nettside-kall).

## Oppsett (0.1)
- Fanelinja (systemets `TabView`): **Oversikt** (bank, å betale, kunder som ikke har betalt, gjøremål for økonomi), **Innboks** (Fiken-innboksen + vedlegg i kasserer-e-posten, med merke), **Bank** (Superføring: banklinjer per bankkonto, velges i menyen øverst til høyre), **Salg** (kunder, fakturaer, søk i fakturalinjer).
- Innboks: hver rad viser hvilken leverandør appen tror det er (og vanlig konto). Trykk = Bokfør kjøp med forslaget ferdig utfylt. E-postvedlegg: sveip til høyre = send til Fiken-innboksen, til venstre = «Ferdig» (ikke et bilag) med angre-boble.
- Bokfør kjøp: bilaget øverst (Hurtigvisning), så hvorfor appen kjente igjen leverandøren og varsel ved uvanlig beløp, så leverandør med «Pleier: …», bilagsfelt, linje og betaling.
- Salg: «Ny faktura» nederst i søylen (uthevet). Kunde → «Pleier å fakturere» (vanlige linjer med siste pris) og fakturaene; sveip/langt trykk «Lik denne» lager ny faktura med samme linjer og referanser.
- Gjøremål: trykk eller sveip for å krysse av, angre-boble nederst.
- Innlogging: samme konto som Gjøreliste, spørres ved oppstart.

## Bank (0.2)
- Liste over linjer som ikke er ført, nyeste først; sveip til venstre = Ignorer (angre-boble). Ignorerte linjer nederst, dempet.
- Linje: beløp/dato/tekst, «Fikens forslag» (beste først, stjerne), «Bilag som kan passe» med eget søkefelt, «I e-posten, med samme beløp».
- «Legg til» og «Registrer» krever bekreftelse. «Registrer» ligger øverst (bekreft-plassen); «Lagre som utkast» er en vanlig rad.
- Fiken-innlogging spørres ved oppstart hvis den mangler, og står som første rad i Bank-fanen så lenge den mangler.

## Endret av Tor 4.12.2026 kl. 23:29 (0.3) – fokus: Superføring og regnskapet à jour
- Fanene: **Superføring** (først, med antall linjer), **Innboks**, **Salg**, **Oversikt**. Gjøremål er fjernet fra appen (Tor: «Fjern dem helt»).
- Superføring er sortert etter hvor lite jobb linjen er: «Klare – bare legg til» (samme beløp og dato som et registrert kjøp), «Bilag funnet», «Trenger deg», «Ignorert». Sveip til høyre på en klar linje = Legg til. «Legg til alle klare (N)» nederst (uthevet), med liste der hver linje kan tas bort, og bekreftelse.
- Linjen: Fikens forslag øverst med «Legg til i …», ellers ferdig utfylt kjøp med beste bilag valgt («Andre bilag» kan foldes ut). Feltene heter som i Fiken: Dato, Beskrivelse, Konto, Mva, Beløp, Betalt fra, Viderefakturer. «Registrer» øverst (bekreft-plassen), «Lagre som utkast» som rad.
- Konto foreslås fra det appen har lært (org.nr., mottaker, ord) og leverandørhistorikken, med en linje som sier hvorfor. Retter Tor kontoen, lærer appen det.
- «Registrert, ikke betalt» i Oversikt kan åpnes (linjer, bilag, KID).

## Kontingent (0.4)
- Overføringer til klubbene («Til: Klubb …») tas ut av de vanlige seksjonene og samles per utbetalingsdag i seksjonen «Kontingent til klubbene» øverst i Superføring.
- Siden for én utbetaling viser arket (velges automatisk ut fra datoen, kan byttes), klubbene med ✓/⚠, en «Kontroll»-seksjon med avvik og banklinjer som ikke står i arket. «Registrer» står i verktøylinja og spør først.
- Google-innloggingen vises som første rad på siden når den mangler (aldri bare i innstillinger).

## Kurs (0.5)
- Inngang: øverste rad i Salg, «Kurs og viderefakturering» (ingen ny fane).
- Lista har to seksjoner: «Trenger deg» (noe er klart til faktura, eller en kostnad er ikke lagt til viderefakturering) og «Ferdige og andre kurs». I tillegg er det en rad for «Annen viderefakturering».
- Kurssiden har disse seksjonene: «Klar til faktura · kunde», «Kostnader», «Kontroll» og «E-post om kurset». Sveip eller hold inne for å rette det kontrollen finner.
- Fakturasiden har kunde, sum og fakturatekst, deretter linjer med avkrysning og redigerbar tekst. «Lag faktura» står i verktøylinja og ber om bekreftelse. Etterpå kommer «Send test til meg» og «Send til kunden», og sendingen ber også om bekreftelse.

## «Legg til alle klare» (0.5.1, Tor 5.12.2026)
- Hver rad viser banklinjen øverst (dato, tekst, beløp) og kjøpet i Fiken den kobles mot under (leverandør, dato, beløp, beskrivelse), med grønne/oransje merker for hva som stemmer.
- Alle klare er avkrysset til Tor tar dem ut – også linjer som blir klare mens arket er åpent. Overskriften sier «N av M blir lagt til»; mens forslag hentes, står det øverst.
- Sirkelen tar en linje ut/inn; trykk på resten av raden åpner hele forslaget med bilag.
