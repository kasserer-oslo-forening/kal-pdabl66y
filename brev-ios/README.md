# Brev – Tors egen e-postapp

En enkel og ryddig e-postapp for iPhone, inspirert av Airmail, men med eget navn, ikon og design.

## Versjon 0.2 kan dette
**Lesing**
- E-post merkes *ikke* som lest når du åpner den (kan slås på under Innstillinger → Lesing)
- Langt trykk på en e-post = titt på innholdet uten at den merkes som lest, med meny for svar, flagg, flytt, arkiver og slett
- Etter arkiver/slett/flytt i lesevisningen går den rett til neste e-post (eller tilbake til lista, om du vil)

**Sveip**
- Du velger selv hva hvert sveip gjør (Innstillinger → Sveip): arkiver, slett, lest/ulest, flagg eller flytt til mappe
- Standard: mot venstre = arkiver / slett, mot høyre = lest-ulest / flagg

**Blandede innbokser**
- Menyen øverst til venstre: Alle innbokser, Ulest, Flagget, hver konto for seg, og dine egne filtre – med antall uleste
- Filtre er smarte postkasser på tvers av kontoene, f.eks. «Foreningen» = alt fra bestemte adresser (Innstillinger → Filtre, eller «Nytt filter …» i menyen)

**Regler**
- «Når Fra inneholder X → arkiver / slett / merk lest / flagg / flytt til mappe»
- Kan gjelde alle kontoer eller én, med én eller flere betingelser (alle eller minst én må stemme)
- Kjøres hver gang innboksen oppdateres, og kan kjøres med en gang fra regelen
- NB: reglene kjører i appen, ikke på serveren – de virker når appen åpnes eller oppdateres

**Ellers**
- Felles innboks for tor@sparhell.no og torsparhell@gmail.com
- Svar, svar alle, videresend, ny e-post, vedlegg
- Passord i iPhone-nøkkelringen

## Slik får du den på telefonen
1. Åpne `Brev.xcodeproj` på Mac-en (dobbeltklikk).
2. Vent til Xcode har hentet pakken SwiftMail (vises nederst i venstre kolonne).
3. Klikk på **Brev** øverst i venstre kolonne → fanen **Signing & Capabilities** → velg ditt Apple-konto under **Team**.
4. Koble til iPhonen, velg den øverst i Xcode og trykk ▶︎.
5. I appen: trykk «Legg til sparhell.no», skriv passordet, trykk **Test tilkobling**, så **Lagre**. Gjør det samme for Gmail.

### Gmail trenger et app-passord
Vanlig Gmail-passord virker ikke. Gå til Google-kontoen → Sikkerhet → Totrinnsbekreftelse (må være på) → App-passord. Lag et som heter «Brev» og lim inn de 16 tegnene i appen.

### Sparhell-serveren
Satt opp med `mail.sparhell.no`, IMAP 993 og SMTP 465. Sier testen nei på sending, prøv SMTP-port 587.

## Hvor ting ligger i koden
| Fil | Hva |
|---|---|
| `Theme.swift` | Alle farger, avatarer og datoformat – endre utseendet her |
| `Views/InboxView.swift` | Innboksen, sveipehandlingene og skriveknappen |
| `Views/MessageDetailView.swift` | Lesevisningen og knappene nederst |
| `Views/ComposeView.swift` | Skrivevinduet, svar og videresending |
| `Views/SettingsView.swift` | Kontoer og innstillinger |
| `Services/MailStore.swift` | Felles innboks, postkasser og kjøring av regler |
| `Models/Rules.swift` | Hvordan regler og filtre matcher e-post |
| `Models/SettingsStore.swift` | Innstillinger, sveip, regler og filtre (lagres på telefonen) |
| `Views/RulesView.swift` | Skjermene for regler og filtre |
| `Services/MailService.swift` | Snakker med e-postserveren (IMAP/SMTP) |

Krever iOS 18 og Xcode 16 eller nyere.

## Postkasser, utsett og signatur (0.6)
- ☰ øverst til venstre velger innboks: alle innbokser eller én konto.
- Trykk på «Innboks ⌄» ved siden av for å bytte til Ulest, Festet, Utsatt, Kladd, Sendt, Arkiv, Søppelpost eller Papirkurv.
- «Fest» er det samme som flagg/stjerne på serveren, så det synkes med Gmail og andre e-postprogrammer.
- «Utsett» lagres bare på telefonen. E-posten blir liggende i innboksen på serveren, men er skjult i Brev til tiden er ute, og da kommer et varsel.
- Signatur per konto: Innstillinger → Signatur.

## Pause en konto (0.7)
Innstillinger → kontoen → «Pause kontoen» (eller sveip mot høyre på kontoen). Kontoen hentes ikke og e-posten skjules i Brev. Ingenting slettes på serveren.

## Angre sending, kladd og «send fra» (0.8)
- Innstillinger → Angre sending (standard 5 s). E-posten holdes igjen, og «Angre sending» vises nederst.
- Avbryt i skrivevinduet spør «Slett kladd / Lagre kladd» som i Apple Mail. Kladder lagres i kontoens Kladd-mappe på serveren og åpnes fra Kladd.
- På hver konto: «Vis innboksen» (av for tor@sparhell.no når den videresendes til Gmail) og «Svar og send fra» (Gmail-svar sendes fra tor@sparhell.no via SMTP, og havner i Sendt der).

## Søk (0.9)
Søkefeltet står i topplinjen til høyre for «Innboks» (eget felt fra 0.13, siden iPhone flyttet systemets søkefelt ned i en egen rad). Søket gjelder mappen du står i (som Spark), eller «Alle mapper». Treff i det som er lastet vises med en gang, og serveren søker i eldre e-post.
- Ord: alle må finnes. `"eksakt frase"`: nøyaktig teksten. `fra:navn/adresse`, `til:…`, `emne:…`.
- Står et søk oppe når du forlater appen, vises det igjen neste gang du åpner den, uansett hvor lenge siden (som Spark). Trykk Avbryt for å gå tilbake til innboksen.
- Uten tekst vises «Nylige søk». Mens du skriver foreslås kontakter (trykk = e-post fra personen) og «eksakt frase», «i emnefeltet», «fra» og «til», så du slipper å huske kodeordene.
- Lista er delt i I dag, I går, Denne uken, Forrige uke og måneder, med én linje forhåndsvisning.

## Lesevisning (0.13)
- Toppen er kompakt: avsender og tid på én linje, emnet under. Trykk på toppen for å se fra-adresse, til og konto.
- Sidemenyen har bare tilbake, arkiver, svar og «…». I «…» ligger svar alle, videresend, fest, lest/ulest, utsett, lag gjøremål, flytt og slett.

## Varsler og brede e-poster (0.14)
- Varselet viser avsender, emne og omtrent fire linjer tekst (som Spark). Teksten hentes før varselet vises, så det endrer ikke størrelse når du holder inne. Brev har ingen egen varselutvidelse som laster noe etterpå, så knappene står stille.
- Hold inne et varsel for **Arkiver** og **Svar** (hurtigsvar). Svaret får Sv:-emne, signatur og sitat, og sendes fra «Svar og send fra»-kontoen. Feiler sendingen, får du et eget varsel om det.
- Brede nyhetsbrev skaleres ned til skjermbredden, som i Mail.

## Adresseforslag og knapper nederst (0.15)
- Når du skriver i Til eller Kopi, foreslår Brev adresser (som Spark). Forslagene kommer fra avsendere og mottakere i e-posten din, kontaktene på telefonen og Google-kontaktene (både kontakter og «Andre kontakter», altså folk du har sendt e-post til fra Gmail). De du ofte har e-post med, kommer først. Trykk på et forslag for å legge til adressen.
- Google-kontaktene krever People API i Google Cloud-prosjektet brev-516113, og at Gmail-kontoen logger inn med Google på nytt én gang (Innstillinger → kontoen → Logg inn med Google), så Brev får lese kontaktene.
- I lesevisningen ligger tilbake øverst, og svar, arkiver og «…» samlet nederst i sidemenyen.

## Mørk modus (0.16)
- Innstillinger → Utseende → **Mørk modus**: Grå (standard, samme mørkegrå som Spark), Lysere grå eller Svart.
- Søkefeltet står rett til høyre for «Innboks ⌄» i topplinjen.

## Lesevisning som Spark (0.17)
- Emnet står øverst. Hver e-post i samtalen er et kort med avsender, dato og «Til: …» i blått (trykk for alle adresser). Eldre svar er foldet sammen med to linjer tekst; trykk for å åpne. Den nyeste er åpen.
- Samtalen finnes via Message-ID/References/In-Reply-To, eller samme emne når det er et svar (Sv:/Re:). Sendt hentes i bakgrunnen, så dine egne svar kommer med.
- I en samtale skjules sitert tekst fra tidligere e-poster bak «Vis historikk».
- Arkiver i lesevisningen arkiverer hele samtalen.
- **Mørk modus i e-postene:** fargene snus (hvit bakgrunn blir kortets grå, svart tekst blir lys), mens bilder snus tilbake. E-poster som allerede er mørke, vises som de er.
- **Møteinvitasjoner** (.ics) vises som et kort med tittel, tid, sted og arrangør, og knappen «Legg i kalender».
- **Vedlegg** vises som store rader med ikon etter filtype, navn og størrelse.
- Bilder som ligger inne i e-posten (cid:), vises nå.

## Svare på invitasjoner (0.18)
- Invitasjonskortet har knappene **Ja**, **Kanskje** og **Nei**. Trykk, så sender Brev et kalendersvar (iMIP, METHOD:REPLY) til arrangøren, slik Mail, Outlook og Google Kalender gjør. Arrangørens kalender oppdaterer svaret ditt automatisk.
- Svaret sendes som adressen invitasjonen gikk til (for eksempel tor@sparhell.no), fra «Svar og send fra»-kontoen.
- Valget ditt huskes på telefonen og vises i kortet. Du kan ombestemme deg og trykke et annet svar.
- «Legg i kalender» legger møtet i din egen kalender. Det skjer ikke av seg selv når du svarer Ja.

## Invitasjoner i kalenderen og ryddigere innboks (0.19)
- **Ja** eller **Kanskje** på en invitasjon legger møtet rett i standardkalenderen (Innstillinger → Kalender), og kortet sier tydelig hvor det ble lagt. Står møtet der fra før (Gmail legger ofte inn invitasjoner selv), legges det ikke inn en gang til. **Nei** tar bort møtet Brev la inn.
- Innboksen har ikke lenger avatarer, kontoprikker eller streker mellom e-postene. Ulest vises med blå prikk.
- Sidemenyen har hvite symboler på grått glass og blå «Skriv ny», som Spark.
- Søk: hvor det søkes og antall treff står på én kompakt linje, uten månedsskiller i treffene. **X** øverst i sidemenyen avslutter søket og går tilbake til innboksen.

## Kalender for invitasjoner, luft og skrift (0.20)
- Møtet legges i kalenderen invitasjonen kom til: kalenderen med samme id som den inviterte adressen (Googles hovedkalender heter det samme som e-postadressen), ellers hovedkalenderen til kontoen e-posten kom til. Standardkalenderen brukes bare hvis ingen av dem finnes.
- Mer luft til venstre i innboksen: blå prikk i margen og teksten litt inn, som Spark.
- Innstillinger → Utseende → **Skrift**: Som Spark (standard), Som Apple Mail, Avrundet, Serif (New York) og Lett. Spark bruker systemskriften med roligere tykkelse (halvfet avsender, vanlig emne).

## Færre tilkoblingsfeil (0.21)
- Brev prøver å koble til opptil tre ganger (etter 1 og 3 sekunder) før det gir opp. Tidsavbrudd skjer ofte rett etter at appen har vært i bakgrunnen eller på mobilnett.
- Tilkoblingene lukkes når appen går i bakgrunnen, så Brev ikke prøver å bruke en død tilkobling neste gang.
- Korte nettbrudd vises ikke. Først når tre hentinger på rad har feilet, står det en rolig grå linje («Får ikke kontakt akkurat nå – prøver igjen»). Innloggingsfeil, som du må gjøre noe med, vises med en gang.

## Uten nett: lese, svare og utboks (0.22)
- **Hele e-posten lagres på telefonen** (tekst, bilder og vedlegg) for alt i innboksen, de nyeste 150, i bakgrunnen etter hver oppdatering. De kan leses og besvares uten nett. E-poster som ikke er åpnet eller hentet på 60 dager, slettes fra telefonen (ikke fra serveren).
- **Utboks:** Alt som sendes legges først i en utboks på telefonen. Uten nett blir det liggende øverst i innboksen («Venter på å bli sendt …») og sendes av seg selv når nettet er tilbake, når appen åpnes, hvert minutt mens appen er åpen, og når iOS kjører Brev i bakgrunnen. Utboksen overlever at appen lukkes. Trykk på linja for å prøve nå, sveip for å slette.
- **Varsel:** Er e-posten ikke sendt etter 15 minutter, får du et varsel («E-post ikke sendt»). Trykk på det for å åpne Brev og prøve igjen. Varselet fjernes hvis e-posten blir sendt før det.
- Feil som krever deg (innlogging, passord) vises med en gang, og e-posten blir liggende i utboksen.

## Sikker sending og kø for arkiver/slett/flytt (0.23)
- E-posten legges i utboksen på telefonen i det øyeblikket du trykker Send, med «send etter» satt til angrefristen. Legger du ned appen i angre-fasen, ber Brev iOS om litt tid, venter ut fristen og sender. Blir appen drept, ligger e-posten i utboksen og sendes neste gang appen åpnes (eller når iOS kjører Brev i bakgrunnen). «Angre sending» tar den ut av utboksen.
- **Arkiver, slett og flytt uten nett:** e-posten forsvinner fra lista med en gang, og handlingen lagres i en kø på telefonen. Den utføres når nettet er tilbake (samme tidspunkter som utboksen). Køen overlever at appen drepes, og e-poster i køen dukker ikke opp igjen ved oppdatering.

## Sikker sending, kladder, vedlegg og kontosynk (0.24)
- **Aldri dobbeltsending:** hver e-post får en fast Message-ID når den legges i utboksen. Feiler et forsøk (f.eks. dekningen forsvinner mens serveren svarer), sjekker Brev Sendt i Gmail før den prøver igjen. Når serveren har tatt imot e-posten, merkes den «sendt» og sendes aldri på nytt.
- **Sendt-kopi (sparhell.no):** sparhell-serveren legger ikke selv en kopi i Sendt, så Brev gjør det. Feiler det, blir kopien liggende i utboksen («Sendt: … · Kopien lagres i Sendt når nettet er tilbake») til den er lagret. Gmail gjør dette selv.
- **Kladden lagres på telefonen mens du skriver** (1,5 sekunder etter siste tastetrykk, `brev-kladder-lokal.json`). Lukkes appen midt i en e-post, åpnes den igjen neste gang. «Lagre kladd» uten nett: kladden lagres i Kladd på serveren når nettet er tilbake.
- **Vedlegg:** ligger som egne filer ved siden av e-posten, ikke inne i JSON-en. E-poster der du har åpnet et vedlegg, beholdes på telefonen i ett år etter at du sist åpnet dem (andre: 60 dager). Vedlegg i utboksen ligger også som egne filer.
- **Kontoene synkes mellom iPhone og Mac** via iCloud-nøkkelringen (kontolista og passord/Google-innlogging). Krever at iCloud-nøkkelring er på. Den nyeste kontolista vinner.
- **Regler i bakgrunnen:** når iOS sjekker e-post i bakgrunnen, kjøres reglene først, og det en regel arkiverer, sletter, flytter eller merker som lest, gir ikke varsel. (Uten ekte push skjer bakgrunnssjekken bare når iOS tillater det.)

## Skrivevindu og lesevisning (0.25)
- Mens du skriver i teksten, foldes Til/Kopi/Fra/Emne sammen til én linje. Trykk på den for å se alt igjen.
- **Legg ved** (binders ved Send): bilder fra Bilder eller filer fra Filer. Vedleggene vises som en rad under emnet og kan fjernes med ⓧ.
- **Minimer** (ved Send): legger utkastet til side. Det blir en egen knapp øverst i søylen, både i innboksen og når du leser en e-post. Trykk for å åpne det igjen akkurat der du slapp. (Vedlegg i et minimert utkast huskes til appen lukkes.)
- **Videresend** er egen knapp ved siden av Svar.
- Arkivert e-post (Arkiv, Gmails «Alle e-poster») har **Til innboks** i stedet for Arkiver. I Gmail kopieres den tilbake til innboksen (gir innboks-etiketten tilbake).
- Arkiver/slett/flytt går tilbake til lista med en gang; serveren gjør jobben etterpå.

## Gjøreliste-innlogging i stedet for felles nøkkel (01.12.2026)
- Brev kobler seg til gjørelista med din vanlige innlogging (samme e-post og passord som i Gjøreliste): Innstillinger → Gjøremål → Gjøreliste-konto på iPhone, Innstillinger → Gjøreliste på Mac. Én gang per enhet; innloggingen ligger bare i nøkkelringen på enheten.
- Funksjonene `brev_*` godtar innloggingen (`is_owner()`). Den gamle felles nøkkelen `BREV_TOKEN` brukes bare til du har logget inn, og fjernes deretter (hemmeligheten, `config.brev-token-sha256` og kodelinjene).

## Usynlig kopi til deg selv fra sparhell (0.26 / Mac 0.8, 01.12.2026)
- Alt som sendes fra en konto der serveren ikke lagrer Sendt selv (sparhell), får deg selv som usynlig mottaker (Bcc). Mottakerne ser det ikke.
- Hvis dekningen forsvinner midt i sendingen, ser Brev etter kopien i innboksene (sparhell og Gmail). Finnes den, kom e-posten fram, og den sendes ikke en gang til.
- Kopien vises ikke i lista og gir ikke varsel. Brev flytter den til papirkurven i alle innboksene, og leter i tre dager etter hver sending. Kopien i Sendt lagres som før.
- Er en av dine egne adresser allerede mottaker, legges ingen kopi til (da er det ekte post til deg selv).

## Krasj i Kopi-feltet og vedlegg ved videresending (0.27)
- Rettet krasj: når adresseforslag dukket opp under Kopi, ble feltet flyttet i visningen mens du skrev i det. Tastaturet lukket seg og appen hang seg opp. Feltene står nå alltid på samme plass.
- **Videresend tar med vedleggene** fra den opprinnelige e-posten. Var e-posten ikke hentet ennå, hentes vedleggene når skrivevinduet åpnes. De kan fjernes med ⓧ.

## Ekte push (0.27, 01.12.2026)
- Innstillinger → Varsler → «Ekte push». Krever innloggingen i gjørelista. Brev sender varselvalg, regler og innlogginger (sparhell-passordet og Google-tokenet, kryptert i Supabase Vault) til serveren.
- Edge-funksjonen `brev-push` (kode i `supabase/functions/brev-push/`) kjøres hvert minutt av cron-jobben `brev-push` når minst én konto er slått på. Den sjekker innboksene med IMAP, hopper over e-post som en regel rydder bort, sender varselet med APNs (nøklene `APNS_KEY_ID` og `APNS_KEY_P8`) og rydder kopien til deg selv.
- **Spamfilter for e-post som bare ligger hos Sparhell.no** (3.12.2026, Edge-funksjonen `brev-spam`, cron `brev-spam` hvert 2. minutt): e-post i sparhell-innboksen som er minst 5 minutter gammel, sjekkes mot Gmail-kontoene. Ligger kopien i Gmails Søppelpost, flyttes sparhell-kopien til Søppelpost. Finnes den ikke i Gmail i det hele tatt (Google avviste den), vurderer Claude Haiku avsender, lenker og tekst, og spam med sikkerhet 80 eller mer flyttes til Søppelpost. Hver natt kl. 05:17 (cron `brev-spam-kontroll`) ser Claude Sonnet på Haikus dommer: feil spam flyttes tilbake til innboksen (ulest), og spam Haiku slapp gjennom (Sonnet minst 90 sikker) flyttes til Søppelpost. Alt føres i tabellen `brev_spam_logg` med grunn og tokenbruk. Appen er uendret – e-posten forsvinner bare fra innboksen.
- Med ekte push på varsler ikke Brev selv fra bakgrunnssjekken (unngår doble varsler). Varselet har emnet, ikke teksten fra e-posten, og knappene Arkiver og Svar virker som før.
- Slå av: bryteren av sletter innlogginger og push-token på serveren. Tabeller: `brev_push_kontoer`, `brev_push_enheter`, `brev_push_oppsett`.

## Regler som Gmails filtre, med forslag fra Claude (0.28)
- **Lag regel** (øverst i søylen når du leser en e-post): et ark forhåndsutfylt med avsenderen. Samtidig ser Claude på e-posten og lignende e-poster fra samme avsender/domene («Claude undersøker …»). Når «Claude har et forslag» vises, trykker du for å fylle ut regelen. Claude prøver å finne et mønster som tar støyen (reklame, kundeklubb, automatiske varsler) uten å ta viktig e-post (kvitteringer, fakturaer, ordre) fra samme avsender.
- Betingelser: fra, til/kopi, emne, hvor som helst (inneholder, inneholder ikke, er nøyaktig, begynner/slutter med), bare med vedlegg. Raske knapper: hele domenet, emnet, sendt til.
- Handlinger (flere samtidig, som Gmail): Arkiver (hopp over innboksen), Merk som lest, Ikke varsle meg, Fest, Flytt til mappe, Videresend til, Slett.
- «Treffer nå» viser hvilke e-poster som passer, og «Bruk også på disse nå» kjører regelen på dem med en gang.
- Med ekte push slipper du varsel for alt en regel stilner, arkiverer, sletter, flytter eller merker som lest (push-serveren er oppdatert). Regler som krever vedlegg varsler likevel, siden serveren ikke ser vedlegg.
- Claude-forslaget går via Edge-funksjonen `brev-regelforslag` (kildekode i `supabase/functions/brev-regelforslag/`), med nøkkelen `ANTHROPIC_API_KEY` på serveren. Det krever innlogging i gjørelista (samme som ekte push). Uten innlogging lager du regelen selv som før.

## Angre-boble, sendelyd og VoiceOver på sveip (0.29)
- Etter Arkiver, Slett og Flytt kommer en liten boble nederst: «Arkivert · Angre» i ca. 5,5 sekunder. Flere på rad slås sammen («Arkivert (3)»). Trykker du Angre, kommer e-postene tilbake på samme plass.
- Selve handlingen ligger i køen på disk og sendes til serveren først når boblen er borte. Den blir gjort selv om du legger ned appen, og etter force-kill neste gang appen åpnes.
- «Til innboks» (fra arkivet) har ingen boble.
- En kort systemlyd spilles når e-posten faktisk er levert (ikke for videresending fra regler). Lydbryteren på telefonen styrer den.
- Sveipene i lista finnes som VoiceOver-handlinger (sveip opp/ned på raden). Med «Reduser bevegelse» glir ikke raden ut; handlingen skjer med en gang.

## Delt visning, roligere sveip og kalender i leseren (0.30)
- Indre skjerm på Duo: lista til venstre og e-posten til høyre, skillet ved bretten. Kalenderen bruker hele bredden.
- Sveip-bort går roligere ut (ca. 0,4 s) og gir et lite «dunk» når raden er borte.
- Arkiverer du fra leseren, ser du raden gli ut av lista når du er tilbake.
- Varsler: bare «Arkiver» når du holder inne.
- Invitasjoner viser uka møtet er i, fra kalenderen din. Trykk på uka for hele kalenderen.
- Kalenderknapp i leseren. Er det en invitasjon, åpnes måneden med møtet, og møtet står i oransje.

## Regler i bakgrunnen, Arkiver øverst og rikere invitasjoner (0.31)
- Lagrer du en regel som arkiverer/sletter/flytter, kommer du rett tilbake til innboksen. Alle treffene skjules med en gang og tas én og én i bakgrunnen. Det som ikke gikk, dukker opp igjen etter et minutt med rødt emne og en linje om hva som skjedde.
- Arkiver er første knapp under tilbake-pila i leseren.
- Kalenderen viser heldags- og flerdagshendelser som ett bånd, som i Almanakk.
- Invitasjoner: datoflis med år når det ikke er i år, deltakere («Vis alle»), beskrivelse, og selve meldingen bak «Åpne tilhørende melding».
- Uka under invitasjonen viser måned og år, og kan vise uka før og etter.

## Claude utvider regler du har (0.32)
- Når du trykker «Lag regel», ser Claude også på reglene du har (og noen e-poster hver av dem fanger).
- Er e-posten samme slags som en regel du har (for eksempel «bygg feilet» fra GitHub, bare for Referat i stedet for Brev), foreslår Claude å utvide den regelen i stedet for å lage en ny: «Claude vil utvide «…»».
- Trykker du på forslaget, endres betingelsene på den regelen. Handlingene beholdes. Arket heter da «Utvid regel», og lagring oppdaterer regelen du har.
- Tar den utvidede regelen ikke lenger noe den tok før, står det en advarsel. «Lag heller en ny regel» går tilbake til en ny regel.
- Handler e-posten om noe annet, blir det en ny regel som før.

## Gjøremål hukes av når du svarer, og Send til Fiken (0.33)
- Brev finner nå gjøremålene den daglige kjøringen lager fra e-post (via Gmail-tråden i lenken), ikke bare de som er laget i Brev. Funksjonen `brev_oppgaver_for_epost` hadde en feil som gjorde at koblingen via Message-ID aldri traff; den er rettet.
- Svarer du på en e-post med et åpent «Svar …»-gjøremål, står det «Huk av gjøremålet når du sender» under emnet (på som standard). Når svaret er levert, hukes gjøremålet av, og boblen nederst har «Angre». Gjentakende gjøremål røres ikke.
- **Send til Fiken:** Fyll inn NLF Oslo sin Fiken-adresse i Innstillinger → Fiken. Da får e-post med PDF og ord som faktura/KID/forfall en grønn «Send til Fiken» på raden og et kort øverst i e-posten (med «Ikke faktura»). Brev videresender e-posten med vedleggene. Etterpå står det «Sendt til Fiken» med tidspunkt. Også i menyen ved langt trykk.

## Fiken-skall, del 1 (0.34)
- Legg inn brukernavn og passord til Fiken og Aritma under Innstillinger → Fiken → «Innlogging til Fiken og Aritma». De ligger i nøkkelringen.
- På en faktura: «Betal via Fiken». Claude leser PDF-en og viser leverandør, beløp, forfall, KID og kontonummer, som du kan rette. Er kontonummeret endret siden forrige faktura fra samme leverandør, kommer et oransje varsel.
- «Betal via Fiken» i arket åpner Fiken i skallet og logger inn (koden Fiken ber om hver 90. dag, taster du selv). Over Fiken står verdiene fra fakturaen: trykk på et felt i Fiken, så på verdien, så fylles den inn.
- Hos Aritma kommer et kodefelt. Koden kan komme fra forslaget over tastaturet eller fra Snarveier (`brev://kode?k=123456`). «Godkjenn» legger koden inn og sender.
- **Kartlegg siden** (øverst i søylen): sender feltnavn, etiketter og knapper på siden du står på (aldri verdier) til tabellen `brev_sidekart`, så Claude kan lage automatisk utfylling av hele kjøpet og betalingen.

### Snarvei for koden fra Aritma
1. Snarveier → Automasjon → Ny → Melding → «Melding inneholder»: `verifikasjonskode for Aritma`. Velg «Kjør umiddelbart».
2. Handling «Finn treff i tekst» (Match Text): mønster `\d{6}` i «Snarveiinndata».
3. Handling «Åpne URL-er»: `brev://kode?k=` + «Treff».

## Arkiver i alle kontoene (0.35)
- Innstillinger → «Samme e-post i flere kontoer» → **Arkiver i alle kontoene** (på som standard). Arkiverer, sletter eller flytter du en e-post, arkiveres samme e-post (samme Message-ID) i innboksen til de andre kontoene også. Det gjelder også regler.
- **Rydd opp nå**: arkiverer det i sparhell-innboksen (de nyeste 3000) som du allerede har arkivert eller slettet i Gmail. E-post som ligger i Gmail-innboksen, eller som ikke finnes i Gmail i det hele tatt, røres ikke. Kjøres av seg selv én gang første gang Brev åpnes med 0.35; status står i Innstillinger.

## E-posten ferdig lastet, avmelding, navn og svar (0.36)
- **Hele e-posten lastes ned med en gang varselet kommer** (push vekker Brev i bakgrunnen), også bildene. Bildene lagres inni e-posten på telefonen, så den ser riktig ut uten dekning. Høyden huskes, og e-posten måles på nytt hver gang noe endrer størrelse.
- **Avmelding i bakgrunnen**: trykker du på en avmeldingslenke, åpnes ikke Safari. Brev bruker ett-trykks avmelding fra e-posten (List-Unsubscribe) når den finnes, ellers åpner den lenken usynlig og trykker bekreft-knappen. Status vises øverst i e-posten; må siden bekreftes for hånd, får du «Åpne siden».
- **Hvor kommer navnet fra?** Trykk på «Til: …» og så på et navn: du ser navnet som står i e-posten (skrevet av avsenderen) og kan gi adressen ditt eget navn, som brukes overalt i Brev.
- **Svar eller Svar alle**: er e-posten sendt til flere, spør Svar-knappen hvilken du vil ha.
- **Du skriver øverst**: i svar og videresending står markøren over sitatet.

## Søk (0.37)
- **Innstillinger → Søk**: søkefeltet i topplinjen, som søkeknapp øverst i menyen til høyre, eller begge deler.
- Mens du skriver, får søkefeltet hele linjen (mappen står i «Innboks | Alle mapper» rett under).
- «Ingen treff» legger seg ikke lenger oppå forslagene mens du skriver.

## Raskt søk (0.38)
- Brev har en søkeindeks på telefonen med emne, avsender, mottakere og dato for all e-post de siste 31 dagene (innboks, arkiv, sendt og kladd; Gmail: «Alle e-poster»). Treffene derfra vises med en gang du skriver.
- Serveren spørres når du har sluttet å skrive i et lite øyeblikk, og fyller på med eldre treff og treff i selve teksten.
- Indeksen hentes på nytt i bakgrunnen høyst hvert 20. minutt (ved oppdatering og når du begynner å søke). Slettet e-post tas ut med en gang.

## Skrivevinduet og Utboks (0.39)
- Send står først i menyen til høyre, så den ikke forsvinner når det blir trangt (for eksempel ved innkommende samtale).
- «Kopi/Bcc» viser Kopi og Bcc (blindkopi) og setter markøren rett i Kopi.
- Lavere linjer for Til, Kopi, Bcc og Fra; emnet står stort.
- Du kan rulle teksten forbi siste linje. Ruller du, foldes toppen sammen; trykk på emnet øverst for å åpne eller folde den.
- **Utboks** i «Innboks ⌄»-menyen: alt som venter på å bli sendt, med status («Sendes om 4 s», «Venter på nett», «Ikke sendt: …», «Sendt · kopien lagres i Sendt»). Sveip eller trykk lenge for Send nå, Rediger og Slett. Raden øverst i innboksen åpner Utboks.

## Send senere, vedleggsvarsel, regler (0.40)
- **Send senere**: hold inne Send-knappen. Om 1 time, i kveld kl. 18, i morgen kl. 08, mandag 08:00 eller «Velg tidspunkt …». E-posten ligger i Utboks som «Planlagt …» og kan sendes nå, redigeres eller slettes der. Sendes fra telefonen: når tidspunktet kommer mens Brev er åpent, eller neste gang Brev vekkes (ny e-post med push, bakgrunnssjekk eller når du åpner appen). Er den ikke sendt 15 minutter etter tidspunktet, får du et varsel.
- **Vedlegg mangler**: står det «vedlagt», «vedlegg», «legger ved», «attached» o.l. i det du har skrevet (ikke i sitatet) og det ikke er noe vedlagt, spør Brev før sending: Legg ved bilder / filer, Send uten vedlegg eller Avbryt.
- **Rediger fra Utboks** tar med seg kladden på serveren, så den slettes når du sender og byttes ut når du lagrer.
- **Regler**: e-post en regel skal arkivere, slette eller flytte, vises ikke lenger i innboksen et øyeblikk før regelen har kjørt.

## Raskere søk og Send senere fra serveren (0.41)
- **Søket husker**: resultatene for de siste søkene ligger i minnet. Bytter du mellom «Innboks» og «Alle mapper», står lista der med en gang, og serveren spørres ikke på nytt de neste 5 minuttene.
- **Treff fra hver konto vises så snart de kommer**, uten at noe forsvinner og kommer tilbake.
- **Søkeindeksen dekker hele siste år** (var 31 dager). Hele året hentes én gang i døgnet; ellers fylles bare de siste dagene på.
- **Forhåndsvisning**: tas fra e-post som er lagret på telefonen; de øverste som mangler hentes samtidig (ikke én og én) og lagres.
- **Søkefeltet** får egen linje i full bredde mens du søker. Resultatene er delt inn i I dag, I går, Denne uken … og eldre år under årstallet.
- **Send senere sendes av serveren** (brev-push, hvert minutt), også når telefonen sover. E-posten legges i tabellen `brev_planlagt` i Supabase til den er sendt, og selve innholdet slettes der når den er sendt. Du får et varsel «Sendt». Send nå / Rediger / Slett i Utboks tar den tilbake fra serveren først. Går opplastingen ikke (uten nett eller ikke innlogget i gjørelista), sender telefonen selv som før.
- **Send senere** ligger nå bak klokkeknappen rett under Send (ikke lenger «hold inne Send»).

## Samtaler, invitasjoner og dobbeltsjekk mot kalenderen (0.42)
- **Samtaler i lista**: svar på samme e-post vises som én rad med antallet ved datoen. Sveip arkiverer/sletter hele samtalen. Innstillinger → «Samle samtaler».
- **Invitasjoner**: deltakerlista er skjult bak «N deltakere» til du trykker. «Åpne tilhørende melding» vises bare når e-posten har mer enn beskrivelsen i kortet.
- **Står møtet alt i kalenderen?** Brev ser etter en hendelse samme dag med overlappende tid og likt eller lignende navn (eller nøyaktig samme tid). Da står det «Står alt i kalenderen» (og «som «…»» hvis du kalte den noe annet), hendelsen vises i oransje med hake, og «Legg i kalender» blir «Står i kalenderen».
- **Lettere å se forslaget**: linje over uka med «NYTT», tittel og klokkeslett, og resten av uka dempes.
- **Legg i kalender** på en invitasjon legger møtet rett inn i riktig kalender (samme som Ja gjør), uten skjema.
- **Bare dine egne kalendere** (hovedkalenderen i hver konto) brukes når Brev sjekker om et møte alt står i kalenderen, og når møtet legges inn. Delte kalendere som «Leder Foreningen» vises, men regnes ikke med. Etter at du har svart Ja/Kanskje står «Legg i kalender» der hvis møtet ikke er i din egen kalender.
- Invitasjoner: «Ja» legger møtet i kalenderen. Vil du ha det inn uten å svare, trykker du den lille kalender+-knappen til høyre i «NYTT»-linja over uka.
- **Fiken**: «Send til Fiken» og «Betal via Fiken» vises på fakturaer også før Fiken-adressen er lagt inn. Første gang du trykker «Send til Fiken» spør Brev om adressen, lagrer den og sender.
- **Samtaler i leseren**: sammenfoldede e-poster sier hva de er: «Ditt svar på invitasjonen: Ja», «Du videresendte til …», «Du til …: tekst» eller begynnelsen av teksten. Alle e-postene i samtalen hentes når du åpner den.
- **Invitasjoner viser alltid året** (også i år), og møter som har vært får «Møtet var for N dager siden» i oransje.
- **Skrivevinduet**: teksten er nå et ekte UITextView. Feltet hopper ikke lenger nedover når du skriver øverst over sitatet, og det er fortsatt luft under siste linje.
- **Svaret ditt i samtalen med en gang** (som Spark): nederst i samtalen står kortet «Du» med teksten og «Sendes om 4 s» / «Sender …» / «Sendt».
- **Standardsignaturer**: ligger i Supabase-tabellen `brev_signaturer` (ikke i koden – repoet er offentlig). Kontoer uten egen signatur får den derfra når Brev starter: kasserer@ den fulle foreningssignaturen, de andre «Mvh / Tor Sparhell».

## 0.43
- **Rettet**: gamle sendte e-poster (f.eks. fra 2012) dukket opp i innboks-lista med «Fetch failed: No body structure received». En ny regel ble brukt på alt Brev hadde lastet, også Sendt og søketreff; det som ikke lot seg arkivere, ble lagt i innboks-lista. Nå gjelder «Bruk også på disse nå» bare e-post i innboksen, innboks-lista tar bare e-post fra innboksen, og umulige arkiveringer tas ut av køen.
- **Fiken-skallet**: kart-knappen heter nå «Lagre siden for Claude» og sier fra med en linje når siden er lagret. Den lagrer bare hvordan siden er bygget (feltnavn og knapper), aldri det du skriver.
- **Fiken: PDF-en lastes opp av seg selv**. Når du står på et kjøp i Fiken (delen «Dokumentasjon»), legger Brev faktura-PDF-en fra e-posten inn i «Last opp» uten filvelger. Knappen «Last opp PDF» øverst gjør det på nytt; den blir grønn («PDF lastet opp») når det er gjort.

## 0.44
- **Fiken: «Godkjenn utbetaling» virker**. Knappen åpner et nytt vindu (banken). Før sto den bare og spant; nå åpnes vinduet inne i skallet. Krysset lukker vinduet først, deretter skallet. Varsler og spørsmål fra siden vises i den oransje linja.
- **Fiken: forslagene godtas av seg selv, men bare når de stemmer**. Når PDF-en er lastet opp og Fiken viser «Gjenkjent: …», trykker Brev på forslagene som stemmer med fakturaen Claude leste. Felt du alt har fylt ut, røres ikke.
- **Fiken dobbeltsjekkes** (Tor: «Fiken kan ta feil, spesielt summen»). Brev sammenligner hele veien det Fiken viser – forslag, utfylte felt og oppsummeringen før «Godkjenn utbetaling» – med fakturaen: beløp, forfall, fakturadato, fakturanummer, kontonummer og KID. Er noe ulikt, står det i rødt øverst («Beløp: Fiken sier …, fakturaen sier …») og telefonen gir en varselvibrasjon. Stemmer beløpet, står «Beløpet stemmer» med grønt hake.

## 0.45
- **Fiken velger riktig foretak selv**: på «Mine foretak» trykker Brev på «Lokomotivpersonalets Forening Oslo» (navnet må stemme helt, siden Klubb Cargonet Oslo har samme org.nr.). Det skjer én gang per side, så du kan bytte selv etterpå.
- **Rettet**: dobbeltsjekken viste «Beløp: Fiken sier 3 094 832 kr» på forsiden. Nå sjekker Brev bare på kjøpssiden og i betalingsvinduet, og bare rader som heter «Beløp» eller «Å betale» (ikke «Sum»/«Totalt»).
- **Kalenderforslag for konferanser og arrangementer**: e-post som inviterer til eller kunngjør en konferanse, et forum, et seminar o.l. med dato (f.eks. «Jernbaneforum 2027 … 3. mars 2027») gir nå forslag om å legge det i kalenderen, som heldagshendelse når det ikke står klokkeslett. Før ble slike e-poster regnet som nyhetsbrev. E-post som er sjekket uten treff, sjekkes på nytt én gang.
- **Kalenderuka også ved forslag**: når Brev foreslår en hendelse fra en e-post («Møte med Øyvind og Håkon»), vises uka fra kalenderen din under forslaget, som ved invitasjoner, med forslaget markert og «Står alt i kalenderen» hvis du har lagt det inn selv.

## 0.46
- **Fiken: ingen falsk beløpsfeil mens PDF-en leses**. 0,00 i beløpsfeltet regnes som «ikke fylt ut ennå», ikke som feil beløp.
- **Fiken: beløpet fylles inn**. Brev trykker også på «Funnet beløp: …» når det stemmer med fakturaen. Har Fiken ikke noe beløpsforslag etter ca. 8 sekunder, fyller Brev inn beløpet fra fakturaen i «Bruttobeløp» selv.
- **Fiken-arket forsvinner ikke lenger**: det vises nå fra toppen av appen. Før lukket det seg når innboksen ble oppdatert, for eksempel etter at du dro ned varslingssenteret.
- **Aritma-innloggingen i to steg**: «Finn bruker» → Fortsett → passord fylles ut og sendes av seg selv (maks noen forsøk, så det ikke går i ring ved feil passord). Brukernavn alene fylles bare på tydelige innloggingssider.
- **Koden fra SMS**: når banken ber om koden, får feltet «Kode fra Aritma» fokus av seg selv, så tastaturet viser koden fra Meldinger. Det virker også med «Ikke forstyrr», der selve varselet ikke vises.

## 0.47
- **Fiken går rett til nytt kjøp**: etter at foretaket er valgt, trykker Brev «Jeg har kjøpt noe» (én gang, før PDF-en er lastet opp).
- **Lim inn koden**: ved «Kode fra Aritma» er det en lim inn-knapp. Hold inne SMS-varselet → Kopier kode, og trykk på knappen; koden legges i Aritma uten spørsmål om tilgang. Godkjenn trykker du selv.
- **Koden helt av seg selv**: Brev har handlingen «Send koden til Brev» i Snarveier. Automatiseringen må Tor lage selv (Apple lar ikke apper eller filer lage automatiseringer): Automatisering → + → Melding → Avsender «Aritma AS» → Kjør umiddelbart → handlingen «Send koden til Brev» med Meldingsinnhold. (`brev://kode?k=…` virker fortsatt.) iOS foreslår ikke alltid norske SMS-koder over tastaturet.
- **Fiken-arket lukkes ikke av sveip**: å dra ned varslingssenteret ble tatt som «dra ned for å lukke» på arket. Nå lukkes Fiken-arket bare med krysset.

## 0.48
- **Fiken-skallet er tatt bort** (Tor 2.12.2026: «dropp autoutfyllingen, gå for videresending eller full API»). Knappen «Betal via Fiken», arket med Fiken/Aritma, kodefeltet og «Send koden til Brev» er borte. Innloggingene til Fiken og Aritma slettes fra nøkkelringen, og økten fra nettsidene fjernes, første gang 0.48 starter. Tabellen `brev_sidekart` er slettet.
- **Send til Fiken** (videresending til Fikens innboks-adresse) er som før.

## 0.49
- **Regler deles med Macen** (`RegelSynk`): regler du lager eller endrer på én enhet, kommer til den andre. Push-serveren bruker samme liste.
- **«Fetch failed: No body structure received» rettet**: får ikke Brev hentet en e-post på UID-en den har (flyttet, arkivert, gammel søkeindeks), letes den opp på Message-ID i mappen, innboksen, arkivet og Sendt. Gjelder både iPhone og Mac.
- Avmeldingen (`Unsubscriber`) ligger nå i `Services/` og brukes av begge appene.
- **Smarte filtre deles med Macen** via `brev_push_oppsett.filtre` (RPC `brev_push_filtre`), sammen med reglene.

## 0.50 (Mac 0.11)
- **Påminn meg hvis ingen svarer**: i klokke-menyen ved Send velger du «Om 1 dag / 3 dager / 1 uke» før du sender. Har ingen svart innen da (ingen e-post som viser til den du sendte), får du et varsel, og øverst i innboksen står «Ingen svar fra …» med «Følg opp» (nytt svar i samme samtale). Sveip: Ferdig eller utsett. Kommer det svar, forsvinner påminnelsen av seg selv. (`Services/Oppfolging.swift`)
- **Send og arkiver**: i samme meny når du svarer – svaret sendes og samtalen arkiveres (Mac: ⌥⌘↩).
- **Formatering**: knappen «Formatering» (Aa) slår på fet, kursiv, understreket og punktliste (linje over tastaturet; Mac: ⌘B/⌘I/⌘U og knapper over teksten). Standard er ren tekst. Med formatering sendes e-posten både som ren tekst og HTML (`Services/RikTekst.swift`).
- **Skriv ut / lagre som PDF**: i «…»-menyen i e-posten (iPhone: utskriftsvinduet, Del → Arkiver i Filer). Mac: skriver-knappen eller ⌘P, og «Lagre som PDF …».
- **Del til Brev**: Brev står i delemenyen i Bilder, Filer, Safari og andre apper (bilder, filer, lenker og tekst). Det du deler, blir en ny e-post med vedleggene. Utvidelsen er `BrevShare` (bundle-ID `no.sparhell.brev.share`, godkjent av Tor 2.12.2026). Den legger det som deles i den delte nøkkelringgruppen (`58JTXHRBED.no.sparhell.brev.widget`, samme som widgeten) og åpner `brev://del?id=…`; appen henter og sletter det (`Services/DelPakke.swift`). Maks ca. 20 MB.
- **Rettet: gamle e-poster (2012/2023) i innboksen som ikke kunne åpnes.** Årsaken: flere ting brukte samme IMAP-tilkobling samtidig. Søkeindeksen valgte «Alle e-poster» mens innboksen ble hentet, så «de 60 nyeste» ble lest fra feil mappe og merket som innboks – derfor gamle e-poster og «No body structure received». Nå går én mappe-operasjon om gangen per konto (`MailService.inMailbox` har en lås), og søkeindeksen bygges på nytt én gang. Gjelder iPhone og Mac.
- **Alle Brev-varsler i én stabel** i varslingssenteret (thread-id «brev» både i appen og i push-serveren, brev-push v6), i stedet for én stabel per konto.

## Adressesjekk og forklarte sendefeil (0.53, Tor 2.12.2026)
- Brev sjekker mottakeradressene før sending. Er en ugyldig (for eksempel `navn@firma@no`), sier Brev fra med en gang og foreslår retting (`navn@firma.no`).
- Avviser e-postserveren e-posten (ukjent mottaker, for stor osv.), prøver Brev ikke igjen i det uendelige: den stoppes i Utboks med grunnen, og du får varsel med en gang.
- Varselet «E-post ikke sendt» forteller alltid hvorfor.

## Ingen e-post skjules (0.56, Tor 2.12.2026)
- «Vis innboksen» av betyr nå bare at **dubletter** skjules: e-post som ligger i en annen innboks også (f.eks. videresendt til Gmail). Alt som bare ligger i den kontoen, vises alltid og varsles.
- Bakgrunn: fakturaer til tor@sparhell.no ble ikke vist fordi innboksen var skjult og videresendingen til Gmail ikke kom fram.
- 0.57 / Mac 0.17: e-post som vises fra en skjult innboks, får et oransje merke «Bare i <konto>» i lista, så det synes at den ikke kom fram til den andre kontoen.
- 0.67 / Mac 0.35: e-post som bare ligger i en skjult innboks, sjekkes mot Søppelpost i Gmail. Har Google lagt nøyaktig samme e-post (samme Message-ID) i spam, vises den ikke i innboksen – Gmail-kopien ligger i Søppelpost i Brev. Ingen treff, ingen Message-ID eller feil i sjekken: den vises som før med «Bare i …». Brev gjetter aldri selv om noe er spam.
## Lenker, mottakere og kontakter (0.57 / Mac 0.17, Tor 2.12.2026)
- Ren tekst: Outlook-lenker (`tekst<https://…>`) og Proofpoint-lenker («urldefense») vises bare som teksten, og den peker til den ekte adressen. Gjelder også sitatet når du svarer.
- Hold på et navn i Fra/Til/Kopi (Mac: klikk): Kopier adressen, Kopier navn og adresse, Ny e-post, Legg til i Kontakter.
- Adresseforslagene husker alle du har hatt e-post med (lagres i `brev-kjente.json`), ikke bare det som er lastet. Folk du har skrevet til, kommer først. Mac bruker nå også Kontakter.

## Møteforslag leser vedlegg og sjekker kalenderen (iOS 0.58 / Mac 0.22, Tor 3.12.2026)
- E-post med PDF-vedlegg (innkallinger, sakslister): teksten i PDF-ene leses (PDFKit), og Claude (Edge-funksjonen `brev-hendelse`, Haiku) finner tid og sted og sjekker mot kalenderen de neste fire månedene – også forkortede navn («SV FSmøte» = «Fylkesstyremøte»). Bare e-post med PDF bruker Claude; resten gjøres gratis på enheten. Ikke innlogget/ingen nett: modellen på enheten får vedleggsteksten.
- Modellen gjetter aldri klokkeslett lenger.
- Står møtet alt i kalenderen (samme dag og under en halvtime fra hverandre, samme navn, eller Claude fant det), foreslås det ikke. Kommer det likevel opp, står «Står alt i kalenderen: «…»» med OK i stedet for «Legg til».
- Alle e-poster sjekkes på nytt én gang (ScanCache versjon 3).

## Poeng i Brev, sammen med Gjøreliste (iOS 0.59 / Mac 0.24, Tor 3.12.2026)
Samme poeng og dagsmål («mer ut enn inn») som Gjøreliste. Databasen regner (`brev_poeng_status`, `brev_poeng`), Brev viser (`PoengStore`).
- **E-post med gjøremål:** oransje «+30» på raden (poengene gjøremålet gir, `pts` fra `brev_oppgaver_for_epost/_traad`). Arkiverer du den (fra innboksen), er gjøremålet gjort: full poeng og én «ut» i dagsmålet. Svar huker av som før.
- **Arkivert uten gjøremål:** 2 poeng (én wins-rad per dag, `brev-arkiv-<dag>`), teller ikke i dagsmålet. Regler gir ingenting.
- **Svar uten gjøremål:** 10 poeng og én «ut» i dagsmålet (`brev-svar-<hash>`; Gjøreliste teller disse i `lukket`).
- **Tom innboks** (alle kontoene, utsatt teller ikke): +25 første gang hver dag (`brev-tom-<dag>`) og egen rekke. Den tomme lista sier «Tom innboks! +25 poeng. N dager på rad.»
- Poengene vises med en gang i angre-boblen («Arkivert · +30») og ved poengene, og lagres når angre-tiden er over. Angrer du, tas de bort.
- **Hvor:** iPhone under tittelen («48 p i dag · 3/8»), Mac nederst i sidemenyen (ring, poeng, til dagsmålet, tom-innboks-rekke).
- Ikke bygget ennå: kombo og gull ×3 i Brev (finnes i Gjøreliste).

## Lenker åpnes i Brev (iOS 0.60 / Mac 0.24, Tor 3.12.2026)
- Nettsider fra e-post åpnes i Brev, så du kan f.eks. godkjenne en EHF-faktura i Fiken uten å forlate appen. iPhone: Apples Safari-ark (SFSafariViewController). Mac: eget vindu «Nettside» (WKWebView) med tilbake/frem, last inn på nytt, del og «Åpne i Safari»; nedlastinger går til Nedlastinger. Innloggingen huskes i Brev.
- Av/på: Innstillinger → «Åpne lenker i Brev» (`Nettleser.nokkel`, standard på). mailto: og tel: går til systemet.
- Mac: «Send til Fiken»-knappen på fakturaradene i lista, som på iPhone.
- iOS 0.61 / Mac 0.25: står møtet alt i kalenderen, vises forslaget likevel – med «Står alt i kalenderen: «…»», uka og OK, men uten «Legg til» (før ble det skjult helt, og Tor lurte på hvorfor det ikke kom noe). Kalenderikonet på raden vises bare for møter som ikke står der. ScanCache versjon 4.

## Ryddigere e-post (iOS 0.62 / Mac 0.26, Tor 3.12.2026)
Design: claude.ai/artifact/GPzef1AfaoBWHcCaeWd6Gq (raden «Ryddigere e-post»).
- Kalenderforslaget er én boble: tittel, når og hvor, «Samme dag: …» (det andre i kalenderen den dagen), Legg til / Nei takk og «Vis uka». Uka er lukket som standard og åpnes inni boblen.
- Gjøremålet står ikke lenger øverst i e-posten. iPhone: knapp i søylen (oransje «Gjøremål +20», eller «Forslag til gjøremål»), som åpner et ark med frist, poeng og «Huk av og arkiver». Mac: oransje knapp i verktøylinja med et lite vindu med det samme. Uten gjøremål: knappen lager et nytt, som før.

## Mac 0.27 (Tor 3.12.2026)
- Enkelttastene (A, E, Delete …) virker bare i hovedvinduet, ikke i nettleser-, skrive- eller kalendervinduet. Før åpnet A «Ny e-post» når du skrev i et felt på en nettside.
- Passord-appen fyller ikke ut i nettleseren inne i Brev (Apple gir ikke andre apper det på Mac). Har siden et passordfelt, blir knappen «Logg inn i Safari» tydelig i verktøylinja. Logger du inn i Brev-nettleseren for hånd én gang, huskes innloggingen.
- Mac 0.28: Tab i Til/Kopi/Bcc velger det øverste kontaktforslaget (uten forslag går Tab til neste felt).
- Mac 0.29: Svar, Svar alle og Videresend skrives under samtalen i hovedvinduet, som i Gmail. Knappen ↗ flytter svaret til eget vindu. Bytter du e-post, står svaret der når du kommer tilbake; starter du et nytt svar et annet sted, flyttes det påbegynte til eget vindu. I e-poster åpnet i eget vindu åpnes fortsatt et skrivevindu.
- Mac 0.30: Stor «Send og arkiver»-knapp (grønn) ved siden av Send når du svarer, både under e-posten og i skrivevinduet (⌥⌘↩).
- iOS 0.63 / Mac 0.31: Trykk på et e-postvarsel henter bare den ene e-posten, så den åpnes med en gang i stedet for å vente på at alle innboksene er hentet (tok ~30 s).
- Mac 0.32: Holder du musa over en lenke i e-posten, står adressen nederst til venstre (som i Safari). Klikk på «Avmelding» i e-posten spør først «Meld deg av …?» og viser etterpå om det gikk (eller tilbyr å åpne siden).
- iOS 0.64: Trykk på «Avmelding» i e-posten spør først og viser etterpå om det gikk, som på Mac.
