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

## Superføring som økter (0.6, Tor 5.12.2026: «Ja bygg som dette», med Gjørelistes fokus på dopamin)
Bakgrunn: forsiden med alle 104 linjene var en passiv dump som ikke inviterte til å komme i gang.
- **Forsiden:** poengtoppen (unntak fra «ingen hero-bokser», som Gjøreliste-toppen): poeng i dag (stort tall), «N igjen», stripe mot dagsmålet (10 linjer, eller færre om det er færre igjen; grønn og «alt nå er bonus» når det er nådd), brikker på én linje som ruller sideveis: «À jour til <måned>», dager på rad, ført i dag, rekord.
- Under: **økter**, eldste linjer først: «Ferdige forslag» (+5 p/linje), «Kontingent <dato>», «Bilag funnet» (+10), «Trenger deg» (+20). Hver rad: antall, tidsanslag og poeng. «Alle linjer» (den gamle lista med søk, sveip og «Legg til alle klare») ligger bak egen rad.
- **«Start»** nederst i søylen (uthevet, der tommelen hviler) åpner den letteste økta.
- **Én linje om gangen:** tittel «3 av 17». Klare linjer viser banklinja over kjøpet, med **Godkjenn** øverst (bekreft-plassen, ingen ekstra dialog – trykket er godkjenningen) og **Hopp over** nederst. Andre linjer bruker Banklinje-siden (Registrer med bekreftelse som før) og går videre av seg selv. «+N» spretter opp, haptikk ved hver førte linje.
- **Ferdig-skjermen:** poeng i økta, linjer ført, hvor à jour regnskapet nå er, rekke, konfetti, og «Fortsett med» neste økt.
- **Poeng** i samme system som Gjøreliste (tabellen `wins`, `src` `regnskap`/`regnskap-bonus`, RPC `regnskap_poeng`): teller i det store tallet i Gjøreliste. Bonus: dagsmål +25, økt med minst 5 førte +25, måned ført +50 (melding «Mai 2026 er ført!»).

## Tonet ned og ryddet søylen (0.6.1, Tor 5.12.2026)
- Tor: «mer fokus på regnskap og å fullføre linjer, ikke poeng på den måten». Regnskap viser ikke lenger poeng: toppen viser **linjer igjen** (stort tall), **ført i dag**, stripe mot dagsmålet (10 linjer) og «À jour til <måned> · N igjen i <måned>». Ingen rekke- eller rekordbrikker. Øktene viser antall og tid, ikke poeng. «+N» erstattet av «✓ Ført». Ferdig-skjermen viser linjer ført og hvor à jour regnskapet er; konfetti bare når en hel måned er ført i økta.
- Poengene lagres fortsatt i bakgrunnen (`wins`), så de teller i Gjøreliste – de vises bare ikke her.
- **Ingen «…»-menyer i økta og på banklinja.** «Ignorer linjen» er en vanlig rad nederst i innholdet. Søylen i økta: Tilbake, Godkjenn (øverst), Hopp over (nederst).
- **Fanelinja skjules mens en økt pågår** (fokus, som en treningsøkt), så søylen bare har knappene for linja. Tilbake/sveip fra kanten tar deg ut.
- «Se hele forslaget med bilag» er borte fra økta (den viste ikke noe nytt). «Vis bilaget» vises bare når Fiken har sendt med en fil.
- Fremdriften i økta står i undertittelen («Ferdige forslag · 3 ført»), ikke som en egen stripe-rad.

## Designskissen (0.7, Tor 5.12.2026: «Ser ut som bra design kjør på»)
Skissen: lerretet «Regnskap – designskisse» (claude.ai/artifact/3Rn7xGa4kHtyF8e1ifyDYp). Prinsipper: måneden er enheten, bilaget er beviset, én beslutning per skjerm, appen leter og Tor velger, rolig milepæl i stedet for poeng.
- **Forsiden:** toppen viser neste måned å bli ferdig med («Mai 2026 · 17 av 40 ført», stripe) og året som tolv felt (grønt = ført, tint = nå, grått = ikke ført). «40» er antallet linjer måneden hadde da appen først så den (lagres på telefonen). Under: «I mai – letteste først» med farget prikk, forklaring og antall: Klare til godkjenning (grønn), Kontingent <dato> (lilla), Bilag funnet (blå), Mangler bilag (oransje). Bare linjer i den måneden. «Alle linjer» med en linje om innbetalinger og senere måneder. «Fortsett med <måned>» nederst i søylen.
- **Klar linje i økta:** beløpet stort i midten, mottaker, dato og konto. «Bilaget» viser en miniatyr av kjøpets bilag (laget på telefonen, trykk åpner det). Bilaget hentes fra `fiken.kjop` med RPC `regnskap_kjop_for_linje` (samme beløp, betalingsdato, leverandør) og lastes ned med Fiken-innloggingen. Så «Føres mot», beskrivelse, «Konto» og grønne merker, og «Ført slik N ganger før». Godkjenn øverst i søylen, Hopp over nederst.
- **Mangler bilag / Bilag funnet:** bilagene som kanskje passer vises som kort med miniatyr i en rad som ruller sideveis (valgt har tint-ramme). Trykk velger. Søk og e-post ligger under «Andre bilag» som før.
- **Måned ført:** når den siste linja i en måned føres: rolig skjerm med hake, «Mai 2026 er ført», «à jour til og med mai», «Kontroll mot banksaldo» og «Neste: Juni 2026 · N linjer · M klare» med Fortsett. Konfetti bare her.
- **Kontroll mot banksaldo (0.7.1):** saldoen i Fiken ved slutten av måneden (Fikens API, edge `saldo`) + linjer som ikke er ført ennå = det som skal stå i banken. Tor skriver saldoen fra nettbanken i feltet (huskes på telefonen), og appen viser «Stemmer med banken» eller avviket. På Måned ført-skjermen og som rad «Kontroll mot banksaldo» under «Alle linjer» (alle ferdige måneder i året).
- **Be om kvittering (0.7.1):** rad under «Fant ikke bilaget». Åpner e-postvinduet fra systemet med ferdig tekst (mottakerens e-post fra Fiken-kontaktene hvis den finnes). Ingenting sendes før Tor trykker Send. Uten Mail: teksten med Del.
- **Indre skjerm:** i en økt står linjene til venstre og linja til høyre, delt ved bretten. Trykk i lista hopper dit.

## Oversikt som gjør noe (0.8, Tor 5.12.2026: «Hva er poenget med å liste opp de kundene her, jeg kan jo ikke gjøre noe med det?»)
Skissen: rad 2 på lerretet «Regnskap – designskisse» (hele appen: behov, løsning, hensikt; Oversikt; ubetalt faktura; påminnelse). Regel: **ingen rad uten handling** – hver rad sier neste steg (grønn = kanskje løst allerede, oransje = trenger deg, grå = venter), og trykk eller sveip gjør noe.
- Fanen heter fortsatt Oversikt. Seksjonene: **Penger vi venter på** (forfalte fakturaer, sum over forfall i overskriften; «Ikke forfalt ennå» samlet i én rad), **Regninger vi skal betale** (registrert, ikke betalt), **Bankkontoene**.
- Beløpet er det som faktisk gjenstår (Fikens `outstandingBalance`), ikke fakturabeløpet.
- Ubetalt faktura: sveip til høyre = Påminnelse; trykk = siden «Faktura N»: stort restbeløp, «Kanskje betalt allerede» (innbetaling i Superføring med samme beløp – og KID/navn/Fikens forslag – trykk åpner banklinja), fakturaen (gjelder, datoer, KID, når den er sendt, Vis fakturaen), kunden (e-post, hvordan de har betalt før), «Send påminnelse …» og «Krediter fakturaen …» (rød, med bekreftelse). «Send påminnelse» står også øverst i søylen.
- Påminnelse: ark med Til, ferdig skrevet melding, «Send test til meg» (Fikens forhåndsvisning – regnes ikke som sendt). «Send» øverst (bekreft-plassen) og bekreftelse. Sendes som e-post fra Fiken med PDF-en.
- Registrert kjøp: viser utbetalingen i Superføring som kan være betalingen («Kanskje betalt»), trykk åpner banklinja.
- Bankkonto: trykk bytter til Superføring med den kontoen valgt.

## Funnet i e-post og meldinger (0.9, Tor 5.12.2026: «Når det mangler bilag så søk på kasserereposten … Og sjekk meldingsappene», også private chatter med dem det gjelder)
- På banklinja, når bilaget mangler: egen seksjon **«Funnet i e-post og meldinger»** rett under Bilag (ikke gjemt under «Andre bilag»). Rader med ikon (binders = vedlegg, konvolutt = kvitteringen står i e-posten, snakkeboble = melding), avsender, dato, chat/emne og grønt «Samme beløp». Trykk viser bilaget (Hurtigvisning) eller e-posten. Under hvert funn: «Hent til Fiken-innboksen» (e-post uten vedlegg: «Lagre e-posten som bilag», PDF laget på telefonen). Etterpå velges bilaget på linja av seg selv.
- Den gamle e-postlista under «Andre bilag» er erstattet av seksjonen.
- E-post: hele kasserer-postkassen søkes (Gmail-søk, også PDF-innhold), ikke bare kopien fra november.
- Meldinger: den daglige gjennomgangen leter i foreningschattene og i samtaler med den linja gjelder, og noterer funnet (aldri rett i Fiken). Raden viser hvem, hvilken chat og dato; knappen er «Velg bildet fra Bilder» (Tor lagrer bildet fra chatten først).

## Forsiden er handlinger for hele året (0.10, Tor 5.12.2026: «Hvorfor er ikke forsiden noen store knapper … som gjør det lettere for meg å faktisk starte å gjøre noe?» – «arbeid med året»)
Bakgrunn: 0.7-forsiden var en statusrapport låst til eldste måned. I mars fantes bare «Mangler bilag», så «letteste først» pekte på det tyngste, mens klare linjer i senere måneder var skjult.
- **Øverst: store handlingsknapper** i to kolonner, som smartlistene i Påminnelser (farget symbol, stort antall, tittel, én linje om hvordan). Gjelder **hele året**, eldste linjer først. Knapper med 0 vises ikke. Rekkefølge: **Godkjenn klare linjer** (grønn), **Før med bilag** (blå, også kontingent), **Innbetalinger** (blågrønn), **Finn manglende bilag** (oransje). Trykk starter økta (én linje om gangen, som før).
- **Kontingent er en del av «Før med bilag»** (Tor: «er jo bare Før kjøp fra innboksen, bortsett fra at vedlegget kan være likt for flere linjer»): økta tar kontingentutbetalingene først (én side per utbetalingsdag, samme ark som bilag for alle klubbene, Hopp over nederst), så de andre linjene. Finnes ikke noe ark laget innen tre uker fra utbetalingen, velges ikke noe ark: siden sier «Fant ikke arket for denne utbetalingen» og spør om det er glemt å laste opp (dra ned for å oppdatere, eller velg ark selv).
- **Under: året** (ikke én måned): «2026 · N linjer igjen», tolv felt med antall igjen i hver måned (grønt = ført, grått = noe igjen), «À jour til og med <måned>».
- **«Før året kan lukkes»:** Kontroll mot banksaldo, Fakturer kurs og viderefakturering (samme side som i Salg), Alle linjer.
- **«Start»** nederst i søylen åpner den letteste handlingen (erstatter «Fortsett med <måned>»).
- Ingen egen kontingent-rad på forsiden lenger. Ferdig-skjermen («Fortsett med») og «Måned ført» foreslår neste handling for hele året.

## Utlegg og utbetalinger (0.12, Tor 5.12.2026: «Lag så en egen side i appen for alle disse manglende utbetalingene så jeg kan se det på en mer oversiktlig måte»)
- Inngang: egen seksjon i Oversikt (mellom «Regninger vi skal betale» og «Bankkontoene») med én rad «Utlegg og utbetalinger»: oransje «N ikke betalt · M betalt to ganger?» og summen, ellers grønn «Alle N er betalt». Ingen ny fane.
- Kravene (utlegg og videresendte fakturaer folk har bedt foreningen betale) ligger i `public.regnskap_utlegg`. Siden henter alle banklinjer i år fra driftskontoen og kortkontoen (også ferdig førte) og sjekker selv: samme mottaker (navn eller kontonummer) og samme beløp, eller flere krav betalt samlet. Uten Fiken-innlogging vises gjennomgangen fra databasen, med en linje om det øverst.
- Utlegg som betales fra en konto utenfor Fiken (`annen_konto`, Tor 5.12.: Stigen og Snapa i Klubb Banenor) står grått i egen seksjon **Betales fra en annen konto**, ikke som ikke betalt.
- Seksjonene: **Ikke betalt · sum** (person, hva, når det ble bedt om; sveip til høyre = «Betalt» med angre-boble), **Betalt to ganger?** (to utbetalinger av nesten samme beløp til samme mottaker innen 60 dager), **Betalt i år** (én rad per person, trykk = alle utleggene).
- Kravsiden: beløpet stort, status i farge, Gjelder/Bedt om av/Betales til/Bedt om/Kontonummer (hold inne = kopier), utbetalingen(e) som banklinjer (trykk åpner linja), «Åpne e-posten», «Kopier kontonummeret» og «Marker som betalt».

## Tydelig hva ✓ gjør (0.14, Tor 5.12.2026)
- Alle sider med ✓ (Registrer) har en rad øverst i innholdet som sier hva ✓ gjør, eller hva som mangler når den er grå. ✓ blir aldri grå uten forklaring.
- Alle banklinjer må ha bilag, også innbetalinger.
- Bilag foreslås bare som kort når appen kan si hvorfor (samme beløp, dato nær banklinja, samme navn) – grunnen står på kortet. Resten ligger under «Andre bilag».
- Kontingent: «Føres nå» viser per klubb banklinje, konto, bilag og betalt fra (Fikens ord); «Ført fra før» for seg.

## Presist føringsskjema (0.15, Tor 5.12.2026: «UTROLIG vanskelig å skjønne … et regnskapsprogram må ha et mer nøyaktig og presist design»)
Bakgrunn: en kontingentinnbetaling fra forbundet ble foreslått som «SAFETEC rapport» på 7798 (kostnad), og det var ikke lett å se at det var feil – beskrivelsen hadde ingen etikett, og alle felt så like ut.
- **Banklinja øverst er fakta:** «Penger inn» (grønn) / «Penger ut» (rød) med pil, beløpet stort i samme farge, «Fra/Til <motpart>», bankkontoen og bankteksten. Footer: «Fra nettbanken – kan ikke endres.»
- **Overskriften sier hva som føres:** «Inntekt – føres som salg» (grønn) eller «Kjøp – føres som kostnad» (oransje).
- **Endrebart vs. fast:** felt du kan endre har verdien i appens farge (blågrønn) og pil; Beskrivelse har etikett med blyant. Felt fra banklinja (Dato, Mva, Beløp, Betalt til/fra) er grå med lås. Mangler en verdi, står «Velg» i oransje.
- **Kontoen med kontoklasse:** kontonummeret som farget merke (inntekt grønn, kostnad oransje, balanse grå, finans lilla), navnet og klassen under, og «✦ <hvorfor appen foreslo den>» bare når kontoen er appens forslag.
- **Advarsel i rødt** når kontoklassen ikke passer retningen (penger inn på kostnadskonto, penger ut på inntektskonto). Innbetaling på annet enn inntekts-/finanskonto stopper ✓ («✓ er grå til … en inntektskonto»).
- **«Slik føres det i Fiken»:** posteringen som debet/kredit-tabell (bankkonto og valgt konto) før ✓, med én linje om hva som skjer.
- Byggeklossene ligger i `Foringsdesign.swift` og skal brukes på andre føringssider også (økta, kontingent, bokfør kjøp).

## Bilag på banklinja (0.15.1, Tor 5.12.2026)
- **Trykk på et bilagskort viser bilaget** (ark med Lukk og Velg / Fjern valget øverst). Hold inne: Velg / Fjern valget / Vis bilaget.
- **Valgt bilag kan fjernes:** rad «Fjern valgt bilag» (rød) rett under det valgte bilaget, og sveip på raden. («Uten bilag» inne i «Andre bilag» er borte.)
- **Beløp og retning styrer forslagene:** et bilag med kjent beløp som er et annet enn banklinja, eller en leverandørfaktura på en innbetaling, blir aldri kort eller valgt av seg selv – heller ikke når Fiken foreslår det. I «Andre bilag» står de nederst med oransje «Annet beløp: X». Rekkefølge: samme beløp, samme navn, dato nær, resten.
- **«Påbegynt i Fiken»:** finnes et utkast i Fiken med samme beløp (et feilet forsøk flytter bilaget inn i utkastet), vises det over Bilag med kontomerke, tekst og bilaget, og «Legg bilaget tilbake og slett utkastet» (med spørsmål) – bilaget velges da på linja. Edge-funksjonen `regnskap-utkast` (kilde `regnskap-ios/supabase/utkast/index.ts`).

## Føringsmønsteret i resten av appen (0.16, Tor 5.12.2026: «gjør resten av appen mer likt dette der det gir mening»)
- **Økta, klar linje:** banklinja øverst som på Banklinje-siden. Under: «Kobles til registrert kjøp/salg» (blå, lenke-symbol) med faste grå felt (registrert kjøp, beskrivelse), konto med kontomerke, kontrollene som grønne/oransje rader, og footer om hva Godkjenn gjør (ingenting nytt føres).
- **Kontingent:** «Føres nå» har overskriften «Kjøp – føres som kostnad»; hver klubb viser beløpet i rødt (penger ut), kontoen som kontomerke + navn, og faste felt grå med lås. Ny seksjon «Slik føres det i Fiken» med én debetlinje per klubb og banken i kredit.
- **Bokfør kjøp:** «Hva er kjøpt» har type-overskrift, Beskrivelse med etikett, kontofelt med kontoklasse og advarsel, beløpet i appens farge. «Slik føres det i Fiken» vises når kjøpet er uten mva (med mva fordeler Fiken på inngående mva, så tabellen ville ikke stemt).
