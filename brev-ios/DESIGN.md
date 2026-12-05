# Design – Brev

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** blå, mørk Spark-grå bakgrunn (Tors valg – beholdes).

## Vedtatt (Tor 30.11.2026)
- **Ny e-post nederst i søylen**, der tommelen hviler.
- Innboks-menyen som tittel med `toolbarTitleMenu`, ikke egen tekstmeny i verktøylinja.
- **Søkefeltet blir i topplinja** (Tor 1.12.2026: «Jeg trenger ikke at søkefeltet tar opp en egen linje hele tiden når jeg har så lite vertikal plass»). Det skal ikke flyttes inn i innholdet.
  - Innstilling «Søk» (Tor 1.12.2026, kveld): i topplinjen (standard), som knapp øverst i søylen, eller begge. Mens du skriver, skjules «Innboks ⌄» og søkefeltet får hele linjen.
- Innstillinger flyttes ut av verktøylinja (inn i postkasselista).
- Søkefeltets bredde skal ikke regnes ut fra `UIScreen.main`.
- Sveipet (DirectSwipe) beholdes, men skal ha VoiceOver-handlinger og respektere «Reduser bevegelse».
- Lyd når e-posten faktisk er sendt (følger lydbryteren).
- Indre skjerm: liste og e-post side om side, som Mail.

## Vedtatt (Tor 30.11.2026, kveld)
- Skrivevinduet: toppen (Til/Kopi/Fra/Emne) foldes sammen til én linje mens du skriver i teksten.
- Ved Send (øverst i søylen): «Legg ved» og «Minimer». Minimerte utkast vises som egne knapper øverst i søylen og åpnes med ett trykk.
- Lesevisningen nederst i søylen: Svar, **Videresend**, Arkiver (eller «Til innboks» for arkivert e-post), «…».
- Arkiver/slett/flytt: tilbake til lista med en gang, serveren tar jobben etterpå.

## Vedtatt (Tor 1.12.2026, natt)
- Sveip-bort skal være rolig og tilfredsstillende, ikke «poppe» ut: raden bruker ca. 0,4 s ut, så lukker lista seg.
- Arkiver/slett/flytt fra leseren: tilbake til lista, og raden glir synlig ut der (fargen bak som ved sveip).
- Varsler har bare «Arkiver» (ikke hurtigsvar).
- Invitasjoner: uka fra kalenderen vises under invitasjonskortet, i samme stil som kalenderen. Invitasjonen vises i oransje med stiplet kant.
- Kalenderknapp øverst i søylen i leseren. Med invitasjon åpner den måneden med møtet og viser forslaget i oransje.

## Vedtatt (Tor 1.12.2026, morgen)
- Arkiver står øverst i søylen i leseren, som første knapp under tilbake-pila.
- Kalenderen i Brev følger Almanakk (bånd for flerdagshendelser med navnet én gang). **Fra 3.12.2026 er skjermene felles** (`felles/KalenderSkjermer`, Tor: «Som Almanakk + e-post»): endringer i kalenderskjermene gjøres der og gjelder begge appene. Invitasjoner og forslag fra e-post er Brevs tillegg (`brev-ios/Brev/Views/Kalenderforslag.swift`). Brev Mac bruker Almanakk Macs skjermer (`felles/KalenderSkjermerMac`) i kalendervinduet (`MacKalenderVindu`) fra 3.12.2026.
- Invitasjoner som Spark: datoflis, tid, sted, arrangør, deltakere, beskrivelse og «Åpne tilhørende melding». Året vises når møtet ikke er i år.
- Uka under invitasjonen: måned og år tydelig, ingen ukenummer, knapp for å vise uka før og etter.
- Ny regel som arkiverer: tilbake til innboksen med en gang, treffene skjules mens de arkiveres. Feiler noe, kommer e-posten tilbake etter et minutt med rødt emne og forklaring.
- Regelforslag fra Claude ser på reglene du har og foreslår å utvide en av dem når e-posten er samme slags (Tor 1.12.2026).

## Vedtatt (Tor 1.12.2026, sent kveld) – skrivevinduet
- Send står først i søylen, foran «Legg ved» og «Minimer», så den aldri havner bak «…».
- Til/Kopi/Bcc/Fra er lave linjer med litt mindre skrift (som Spark). Fra er bare adressen med ⌃⌄. Emnet står stort, uten etikett.
- «Kopi/Bcc» i Til-linjen viser Kopi og Bcc og setter markøren i Kopi.
- Luft under siste linje i teksten. Ruller du i teksten, foldes toppen sammen; trykk på emnet øverst åpner/folder den.
- Utboks i «Innboks ⌄»-menyen (under mappene) med status per e-post, Send nå, Rediger og Slett.

## Vedtatt (Tor 2.12.2026, natt) – søk
- Mens du søker, står søkefeltet på egen linje i full bredde øverst i lista (Tor: «da må det dette ned på ny linje så jeg faktisk ser hva jeg skriver»). I topplinjen står «Søk» som et felt du trykker på; «Innboks ⌄» står alltid.
- Søkeresultatene er delt inn som innboksen (I dag, I går, Denne uken, Forrige uke, månedene i år) og eldre år under årstallet.
- Send senere: klokkeknapp i søylen rett under Send (Tor 2.12.2026, valgt framfor å holde inne Send). Knappen åpner et ark med liste (halv høyde), ikke en meny – menyen ble for liten med tastaturet oppe (Tor 4.12.2026).
- Lista samler samtaler: én rad per samtale (nyeste e-post) med antallet ved datoen; sveip gjelder hele samtalen. Kan slås av i Innstillinger («Samle samtaler»).
- Invitasjoner: deltakerne skjult bak «44 deltakere ⌄». «Åpne tilhørende melding» vises ikke når e-posten bare inneholder beskrivelsen som alt står i kortet.
- Uka under invitasjonen: linje øverst med «NYTT» + tittel og tid i oransje, eller «Står alt i kalenderen» i grønt. Andre hendelser i uka dempes. Ligger møtet alt i kalenderen (samme navn, lignende navn eller samme tid), vises den hendelsen i oransje med hake, og «Legg i kalender» blir «Står i kalenderen».
- Invitasjon: ingen stor «Legg i kalender»-knapp i kortet (Ja legger møtet inn). I stedet en liten kalender+-knapp til høyre i «NYTT»-linja over uka (Tor 2.12.2026).

## Vedtatt (Tor 4.12.2026) – Send alltid synlig
- **Send skal alltid være synlig i skrivevinduet, uansett.** Med tastaturet oppe (og en Live Activity i søylen) var søylen så kort at alt havnet i «…», også Send. Når tastaturet er oppe, står derfor bare Send i søylen. Legg ved (binders), Send senere (klokke) og «…» (Formatering, Minimer) står da til høyre i linja «Til: …» over teksten. Uten tastatur er søylen som før.

## Vedtatt (Tor 4.12.2026) – gjøremålet øverst
- **Ett gjøremål øverst i innboksen**, som en lav rad øverst i lista (samme stil som «Ingen svar fra …»), ikke i topplinja – der står søkefeltet til høyre for «Innboks ⌄», og plassen i høyden er knapp. Raden ruller bort med lista. Vises ikke i mapper, utsatt eller mens du søker.
- Trykk på teksten åpner gjøremålet i Gjøreliste (`gjoreliste://task/<id>`, nettsiden hvis appen mangler). Sirkelen til venstre huker av: hake og strek et øyeblikk, så angre-boblen «Gjort · +N p» og neste gjøremål. Sveip mot venstre = Gjort, mot høyre = Vis en annen (hoppes over resten av dagen). Langt trykk: Gjort, Åpne i Gjøreliste, Vis en annen, 👍/👎 «Hjelper dette valget deg i gang?», Skjul linja.
- Undertekst: grunnen (Frist i dag / Kjapp start / Kjapp en / Mye for lite / Viktigst nå) · minutter · poeng.
- Valget skjer gratis i Supabase (`brev_neste_gjoremal`, ingen KI). Tommel ned (netto −2) på en måte å velge på gjør at den hoppes over. Logg i `spill_logg`, eksperiment `brev_neste`.
- Mac: samme rad øverst i lista, med avkrysningsboks, «…»-meny og «Gjort · Angre» i raden i noen sekunder.
- Av/på: Innstillinger → Gjøremål (iPhone), Generelt (Mac).

## Vedtatt (Tor 5.12.2026) – vedlegg skal synes
- I lista (iPhone og Mac) får e-post og samtaler med vedlegg et merke under første linje: binders + filnavn (+ antall flere) i appens farge (`VedleggMerke` i Models). Gjelder hele samtalen, så vedlegg i en eldre e-post i samtalen også synes.
- Sammenfoldede kort i samtalen viser binders + antall i appens farge, ikke en liten grå binders.
- Kalenderinvitasjoner (.ics) og bilder inni teksten regnes ikke som vedlegg her.

## Vedtatt (Tor 5.12.2026) – endre navn og signaturvarsel
- **Endre navn på en kontakt** fra adresseforslagene i skrivevinduet (ⓘ til høyre på raden, eller langt trykk/sveip mot venstre), fra boblene i Til/Kopi (trykk → «Endre navn …») og fra navnene i leseren. Arket «Endre navn» (`Models/EndreNavnArk.swift`, felles med Mac) har navnet øverst og under «Synk navnet til» et valg per sted: Brev på iPhone og Mac (tabellen `brev_navn`), Kontakter (iCloud) og Google-kontakter for hver Gmail-konto. Valgene huskes. Finnes ikke kontakten, lages den.
- **Signaturvarsel:** når navnet på avsenderen ikke stemmer med navnet i signaturen (f.eks. «Nestleder Foreningen» signert «Janne L. Håkonsen»), vises en oransje rad over teksten i e-posten med «Endre navn» (navnet i signaturen er fylt inn) og «…» → «Ikke vis igjen for adressen». Finnes på enheten uten KI (`Models/Signaturnavn.swift`).
