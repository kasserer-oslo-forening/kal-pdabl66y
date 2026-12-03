# Brev for Mac

Mac-utgaven av Brev. Den deler kontoer-, e-post-, regel- og innstillingskoden med iPhone-appen
(`brev-ios/Brev/Models`, `brev-ios/Brev/Services` og `Theme.swift`), mens skjermene er egne Mac-skjermer.

- Tre kolonner som Spark og Apple Mail: postkasser, liste og e-post.
- Hurtigtaster: ⌘N ny, ⌘R svar, ⇧⌘R svar alle, ⇧⌘F videresend, ⌃⌘A arkiver, ⌘⌫ slett,
  ⇧⌘L fest, ⇧⌘U lest/ulest, ⌃⌘S utsett, ⇧⌘N hent ny e-post, ⌘1–6 postkasser.
- Sveip med to fingre på styreflaten (velg handling i Innstillinger → Generelt).
- Skrivevindu per e-post, angre sending, kladd, signatur og «svar og send fra».
- Sjekker ny e-post hvert 2. minutt mens appen er åpen, med varsel og tall på Dock-ikonet.

Bundle-ID er den samme som iPhone-appen (`no.sparhell.brev`), så Mac-utgaven er samme app i App Store Connect.
Tor må legge til plattformen macOS på Brev i App Store Connect før første opplasting går gjennom.

Kontoene logges inn på nytt på Mac-en (de synkes ikke fra telefonen ennå).
Kalender, gjøremål og vær kommer i neste steg.

## Kladd lagres mens du skriver (0.7)
- Skrivevinduet lagres på Macen 1,5 sekunder etter at du sluttet å skrive (samme fil som på iPhone, `brev-kladder-lokal.json`).
- Lukkes Brev, krasjer appen eller går Macen tom for strøm, åpnes skrivevinduene igjen neste gang Brev starter.
- «Lagre kladd» uten nett: kladden lagres i Kladd på serveren når nettet er tilbake.

## Regler, Fiken, samtaler, sveip og adresseforslag (0.9, Tor 2.12.2026)
- **Regler**: Innstillinger → Regler (legg til, rediger, slå av/på, dra for rekkefølge), og høyreklikk en e-post → «Lag regel for <avsender> …». Reglene deles med iPhone via `brev_push_oppsett.regler` (`RegelSynk`): endret på én enhet → lastes opp; nyere på serveren → hentes ned.
- **Send til Fiken**: høyreklikk en e-post, eller knappen i verktøylinja over en faktura. Fiken-adressen står under Innstillinger → Generelt (Brev spør om den første gang).
- **Samtaler som én rad** (som på iPhone, innstillingen «Samle samtaler»), med antall ved datoen. Leseren viser hele samtalen øverst; klikk for å lese en annen e-post i den. Arkiver/slett gjelder hele samtalen.
- **Sveip med to fingre** arkiverer (eller det du har valgt) med en gang når du sveiper langt nok – raden følger fingrene, ingen knapper først.
- **Adresseforslag** i Til og Kopi mens du skriver (kontakter, Google-kontakter og folk du har skrevet med). Retur velger det første.
- **Skrivevinduet lukkes** når du sender, lagrer eller sletter (før sto et tomt vindu igjen).
- **Vedlegg**: binders-knappen (⇧⌘A) eller dra filer inn i vinduet. Vedleggene vises over teksten og kan fjernes.
- **Som på iPhone (feature complete, Tor 2.12.2026)**:
  - Invitasjoner: kort med tid (alltid med år), sted, Ja/Kanskje/Nei som svarer arrangøren og legger møtet i kalenderen, og dagen fra dine egne kalendere («Står alt i kalenderen»).
  - Kalenderforslag fra e-post: «Legg i kalender» legger det rett inn (hovedkalenderen til kontoen), med dagen fra kalenderen din.
  - Vedlegg i e-posten: klikk for å åpne, høyreklikk → Lagre som …
  - Avmelding i bakgrunnen: «Meld av» øverst, og avmeldingslenker i e-posten åpner ikke nettleseren.
  - Gjøremål: knappen i verktøylinja lager et gjøremål i gjørelista fra e-posten.
  - Klikk på avsendernavnet: se hvor navnet kommer fra og gi adressen ditt eget navn.
  - Svaret ditt vises i samtalen med en gang.
  - Skrivevinduet: Bcc, Send senere (klokke-menyen ved Send, også eget tidspunkt), varsel når du skriver «vedlagt» uten vedlegg.
  - Utboks i sidemenyen når noe venter eller er planlagt (Send nå, Rediger, Slett).
  - Standardsignaturene hentes som på iPhone.
- **Dobbeltklikk** på en e-post åpner den i eget vindu (arkiver/slett der lukker vinduet).

## Smarte regler, filtre og kalender (0.10, Tor 2.12.2026)
- **Lag regel med Claude**: høyreklikk en e-post → «Lag regel for …», eller tryllestav-knappen over e-posten. Claude ser på e-posten og lignende e-poster og foreslår mønster, eller å utvide en regel du har. Raske valg: hele domenet, emnet, mottakeren, bare med vedlegg. Viser hvor mange e-poster som treffes.
- **Smarte filtre**: egne postkasser i sidemenyen (Filtre), lages under Innstillinger → Filtre. Deles med iPhone via serveren (`brev_push_oppsett.filtre`).
- **Månedskalender**: «Kalender» i sidemenyen eller ⌥⌘K. Alle Google-kalenderne med farger, dagen til høyre, ⌘← / ⌘→ for måned, ⌘T for i dag, og «Bare mine kalendere».
- **Søket avsluttes** når du klikker Innboks eller en annen mappe i sidemenyen (også mappen du står i).
- **Rettet**: innboksen kunne vise gamle e-poster (2023) som ikke kunne åpnes – se iPhone-README (lås i `MailService`).
- **Innloggingen til gjørelista synes** (Tor 2.12.2026): mangler den, spør Brev om den ved oppstart og forklarer hva som ikke virker uten (regler, filtre, Send senere, gjøremål, signaturer). Så lenge den mangler, står «Ikke logget inn i gjørelista · Logg inn …» nederst i sidemenyen.

## Svar og videresend i hver e-post (0.12, Tor 2.12.2026)
- Nederst i leseruten ligger en flytende kapsel med Svar, Svar alle og Videresend.
- Hold musa over en e-post i samtalelista for å svare på eller videresende akkurat den, uten å åpne den.

## Regler kjøres samlet (0.13, Tor 2.12.2026)
- E-post en regel skal arkivere, slette eller flytte, vises aldri i lista – heller ikke mens serveren jobber.
- Alt som passer en regel, flyttes i én kommando per konto og mappe, ikke én og én.

## Vedlegg (0.15, Tor 2.12.2026)
- Vedleggene vises som store kort med forhåndsvisning øverst i e-posten, med antall og samlet størrelse og «Lagre alle».
- Klikk markerer, **mellomrom** åpner Hurtigvisning (piltastene blar mellom vedleggene), dobbeltklikk åpner i standardprogrammet, og du kan dra et kort rett til Finder.
- Bilder i e-posten (også kvitteringer tatt med mobilen) vises med en gang i full bredde under teksten, som i Spark.

## Hurtigtaster og sitat (0.16, Tor 2.12.2026)
- Innstillinger → Hurtigtaster: enkelttaster som i Spark (E arkiver, # eller Delete slett, R svar, A svar alle, F videresend, C ny, U lest/ulest, S fest, H utsett). Kan endres og slås av.
- Svar: sitatet vises under teksten med en grønn strek (fold ut / fjern med knappene), og mottakeren får det som et vanlig sitat.

## «Bare i …»-merke (0.17, Tor 2.12.2026)
- E-post som vises fra en skjult innboks (fordi den ikke finnes i en annen innboks), får et oransje merke «Bare i <konto>» i lista. Samme som iPhone 0.57.
- Klikk på et navn i Til/Kopi (eller høyreklikk avsenderen): kopier adressen, ny e-post, legg til i Kontakter. Adresseforslag fra Kontakter og fra alle du har hatt e-post med. Proofpoint-/Outlook-lenker i ren tekst ryddes.

## Sveip og arkivering (0.19, Tor 3.12.2026)
- Sveip bruker Apples egne sveip-handlinger (`swipeActions`, samme som Mail på Mac): kort sveip viser knappene, langt sveip gjør den første handlingen med en gang. Knappene og fargene er de samme som på iPhone (Innstillinger → Sveip).
- Arkiver/slett (sveip, E, Delete, høyreklikk) skjuler raden med systemets animasjon før serveren er ferdig (`MacState.fjern`), og neste e-post blir valgt når «Etter arkivering» er «Gå til neste e-post», som i Mail.
- 0.18 hadde et eget sveip med grønn boks; det er fjernet.
- 0.20: «Gjør handlingen med en gang» (Innstillinger → Generelt, samme valg som på iPhone): bare den første handlingen, og den skjer idet du slipper, uten stopp med knapper. Bruker Apples sveip med `onPresentationChanged` (macOS 27) og en monitor som bare ser når fingrene slipper styreflaten.

## Mindre overskrift, vedlegg nederst (0.21, Tor 3.12.2026)
- Mottakerne er samlet til én linje som standard («Til deg og 14 andre ⌄», blå når andre også fikk e-posten). Klikk for å se alle; hvert navn har da menyen med kopier/ny e-post/Kontakter.
- Vedleggene ligger nederst: rett under HTML-e-posten, og etter teksten (før svarknappene) i ren tekst. Quick Look med mellomrom virker som før.

## Samtalen etter hverandre og hele uka i kalenderen (0.23, Tor 3.12.2026)
- Leseren viser hele samtalen etter hverandre i én rulling (`MacSamtaleView`), eldste øverst og den nyeste åpen nederst, som i Spark og på iPhone. Uleste er også åpne. Klikk på en lukket e-post for å åpne den, på avataren for å lukke den. Svarene dine fra Sendt og det som sendes nå står i samtalen. Boksen «N e-poster i samtalen» og kortet «Du svarte …» er borte.
- HTML-e-posten får full høyde (`MacHTMLView(fullHøyde:)` måler siden), og rullingen går til samtalen (`SamtaleWebView`).
- Invitasjoner og møteforslag viser hele uka møtet er i (`MacUkeKalender`) med kalenderen din, og «Uka før og etter», som Almanakk og iPhone. Det nye møtet er oransje og stiplet; står det alt i kalenderen, får den hendelsen en grønn hake.
- E, Delete og høyreklikk → Arkiver/Slett: raden farges grønn (arkiv) eller rød (slett) med ikon, innholdet glir ut til venstre og blekner, så krymper raden bort (`UtgangsAnimasjon`, `MacState.utgang`). Ved sveip gjør systemet utgangen selv.

## Poeng (0.24, Tor 3.12.2026)
- Se brev-ios/README.md («Poeng i Brev»). På Mac: poengkortet nederst i sidemenyen, «+30» på radene, tom innboks feires i lista. Gjøremålene hentes nå også for lista på Mac.
- 0.24: lenker åpnes i Brevs eget nettleservindu (`MacNettleser`), og «Send til Fiken» står på fakturaradene i lista.
