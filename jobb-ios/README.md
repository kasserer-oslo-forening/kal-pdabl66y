# Jobb for iPhone

Én app for jobbsidene. Den erstatter Userscripts i Safari, så skriptene trenger ikke ligge lagret på telefonen.

| Fane | Side | Hva appen legger på |
|---|---|---|
| Dagsverk, Tog, Sirkulærer | tog.personell.vy.no | TOPAS-skallet delt i tre faner: dagsverk med kollegaer og telefonnummer; tog med sanntid, trafikk og FIDO-knapp; sirkulærer. Trykker du på et tog i Dagsverk, åpnes det i Tog-fanen |
| FIDO | fido.banenor.no | FIDO-drakten: kompakt rute og kunngjøringer. Appen sender aldri noe og trykker aldri på noe selv |
| SharePoint | nsbas.sharepoint.com (Operativ driftsinformasjon CN) | Mappetre, vognopptak for dine tog og søk |
| TPO | tpowebservice.nsb.no:8512 | Lagret kopi som ikke krever ny innlogging: dine dagsverk 60 dager fram, hvem som er på jobb på stasjoneringsstedet i dag og i morgen (med ramme og lok), ledige tjenester og varsler. Hentes på nytt hver gang du logger inn, siden TPO logger deg ut etter få minutter |
| GTPS | gtps2.cargonet.no | Fullskjermkart som ikke zoomer ut av seg selv, og lok-søk |
| Lok | alnabru.cnlok.org | Lokparkering som mobilliste |

- **Innlogging:** alle fanene deler innlogging, og den huskes mellom gangene. Passord taster du selv. iCloud-nøkkelringen foreslår passordene som i Safari.
- **Lenker mellom sidene** åpnes i riktig fane. Trykker du på «FIDO for 5071» i TOPAS, havner du i FIDO-fanen.
- **Fanene og knappene** ligger i Apples egne beholdere (TabView, NavigationStack og verktøylinje). Derfor flytter iOS dem ut på høyre side på iPhone Duo, mens de ligger nederst og øverst på vanlige iPhoner. Trykker du på fanen du står i, går du til startsiden. Under **Mer** (⋯) finner du åpne i Safari og telefonliste.
- **Telefonlisten** hentes automatisk fra SharePoint én gang i døgnet. Kilden er den nyeste PDF-en «Telefonliste lokpersonale», som leses i SharePoint-fanen der du er innlogget. Navn og numre lagres bare på telefonen, ikke i koden. Under *Mer → Oppdater telefonliste* kan du hente den på nytt.

## Skriptene

Skriptene ligger i `Jobb/Scripts/` og er de samme som Safari-versjonene. Appen legger dem inn selv og sjekker vertsnavnet før hvert skript kjører (se `PageScript.all` i `Sites.swift`). For å endre utseendet på en side endrer du skriptet og bygger på nytt.


## Interne adresser (ikke i koden)
Repoet er offentlig, så lenken til «Lok til stamme»-skjemaet, navnet på SharePoint-området og mappen for vognopptak står ikke i koden (01.12.2026). Tor legger dem inn én gang under **Innstillinger → Interne adresser**. De lagres bare i nøkkelringen på telefonen. Mangler de, viser raden «Mangler», skjemaet sendes ikke og vognopptak hentes ikke. Legg aldri inn interne adresser, tognumre eller navn i koden eller README.

## Bygge og installere

**Med betalt Apple Developer Program (anbefalt):** `.github/workflows/jobb-ios.yml` bygger appen og sender den til TestFlight når noe i `jobb-ios/` endres på `main`. Den bruker de samme hemmelighetene som Gjøreliste (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID`). Appen er opprettet i App Store Connect (28.11) med bundle-ID `no.sparhell.jobb`. Installer den fra TestFlight-appen på iPhonen.

**Med gratis Apple-ID (fra Mac):**

1. Åpne `jobb-ios/Jobb.xcodeproj` i Xcode.
2. Velg *Signing & Capabilities* → *Team* → din Apple-ID.
3. Koble til iPhonen, velg den øverst og trykk ▶︎.

Med gratis Apple-ID må appen installeres på nytt hver 7. dag.

## Dagsverk-siden (landingssiden)
- **Vognopptak per del:** lenken «Vognopptak» står øverst for del 1 og under overskriften for del 2 i et delt dagsverk, med lengde og vekt for hvert tog når opptaket er funnet. Appen ser etter vognopptak for alle de neste togene dine, ikke bare de samme dag. Fram til avgang ser den etter et nyere opptak hvert 10. minutt (for eksempel når nye vogner settes inn i KRS). Kommer det et nytt, står det «nytt opptak 13:42», og tallene oppdateres. Filen kan hete «1234 …», «1234-…» eller «1234_…», og mappen for dagen før sjekkes også.
- **Forsinket tog:** et tog regnes som pågående til det faktisk er framme der du går av (sanntid fra TOPAS), ikke bare til planlagt tid. Dagsverket, NÅ-merket, Tog-fanen og «neste tog» for lok, FIDO og vognopptak bytter derfor ikke til neste dagsverk eller tog før du er framme. Oppgaver som kommer etter et forsinket tog i samme økt (for eksempel PASS-I-BIL), flyttes like mye.
- **Oppmøtetiden står stort øverst**, med stasjon og dato. Bytt dag med ‹ › ved siden av oppdater-knappen. Ser du på en annen dag enn i dag, står det med oransje under overskriften.
- **Delt dagsverk:** slutter dagsverket et annet sted enn det startet (for eksempel Alnabru → KRS), og neste dags dagsverk starter der innen 22 timer, vises de sammen. Toppen viser begge numrene («Dagsverk 70 → 72»). Hver del får en tydelig overskrift med starttid, dato og startsted, og oppgavene fra del 2 står under del 1.
- **Tog du kjører** står som hvite kort med › – trykk for å åpne toget i Tog-fanen.
- **NÅ** på oppgaven du holder på med viser hvor lenge det er igjen, for eksempel «NÅ · 14 min igjen».
- **Minimert skifte-/parkeringsboks** blir en liten svart knapp på lok-linja (for eksempel «⇄ R54/R42», eller «P R53/–» for parkering). Trykk på knappen for å få fram boksen igjen.
- **Skifting (start):** før første tog fra Alnabru i en økt (til 30 min etter avgang) viser Dagsverk en boks med to svarte felt. *Lok* er forhåndsutfylt med sporet fra lokparkering (R52–R55). *Stamme* velger du selv (R31, R32, R42–R45). Trykk på et felt, så kommer et ark med store sporknapper. «Ring teamleder» ringer teamleder. Første gang skriver du inn nummeret, og det lagres bare på telefonen, ikke i koden. ⌃ minimerer boksen til én linje, og trykk på linja for å vise den igjen. ↻ leser lokparkering på nytt.
- **Parkering (slutt):** på siste tog i økta som ender på Alnabru (og 2 t etter) vises en tilsvarende boks **nederst** i Dagsverk. *Stamme* velges i to trinn: først gruppe 1–4, så spor 1–9 i gruppen (gruppe 2, spor 3 = R23). Eller **G-spor 🎉** rett fra første trinn: da er det bare en kort stopp før noen henter stammen, og boksen blir grønn med «🎉 G-spor 🥳». Parkeringen fra lokparkering vises for hvert lok, for eksempel «714: står på R55 · 706: står på R55». *Lok* er forhåndsutfylt med parkeringen fra lokparkering, med grønn beskjed «✓ Funnet i lokparkering kl. 19:42: planlagt R54» eller rød beskjed om at den ikke er funnet. Mens du kjører siste tog, leser appen lokparkering på nytt ved hver åpning til parkeringen er funnet.
- Valgene huskes på telefonen per tog og dato og ryddes etter 3 dager.
- **Skjemaet «Lok til stamme»** (Microsoft Forms, «Forsinkelser tog / Lok til stamme»): fra 30 min før til 30 min etter avgang med første tog fra Alnabru står det **øverst på Dagsverk** (og som rad i lista 40 min før avgang), med **Ja** og **Nei**. Trykker du, fyller appen ut skjemaet i bakgrunnen (`Scripts/skjema-utfyll.js`):
  1. Dato fra utgangsstasjon (dd.MM.yyyy)
  2. Tognummer
  3. Type rapportering: «Lok til stamme (kun Alnabru)»
  4. Var loket på stammen minst 40 min før avgangstiden: Ja/Nei

  Appen kontrollerer at alle fire felt stemmer, trykker Send og venter på bekreftelsen fra Forms. Raden viser «Sender …», deretter «✓ Sendt kl. 21:42: 29.11.2026 · 1234 · Lok til stamme · Ja». Går noe galt (for eksempel utlogget fra Microsoft), står det «✗ Ikke sendt: …» med knappen **Åpne**, som viser det utfylte skjemaet slik at du kan trykke Send selv. Bruker samme Microsoft-innlogging som SharePoint-fanen.
- **Koder og telefonnumre per sted:** Under oppgavene som går til et sted (eller fra det, først i dagsverket), står kodene for stedet som svarte bokser, og telefonnumrene står som ringeknapper. Står ingenting utfylt, kommer lenken «Legg inn koder og telefonnumre for …». Du legger dem inn og endrer dem i arket «Koder og telefonnumre» (via Endre ved stedet, eller ⋯ → Koder og telefonnumre). Ferdige felt finnes for Ål (dørkode), Kongsvinger, Sørli og Hove (toalettkode) og Kristiansand (ekspedisjonsbygget og nøkkelskap; telefon til Skifteren, Ekspedisjonsbygget, indre port, ytre port og TXP Kristiansand). Du kan legge til flere steder og felt, og sveipe for å slette et felt. Alt lagres bare i nøkkelringen på telefonen, aldri i repoet.
- **Lokboksen** viser når lokparkering sist ble lest («· lest 20:22»), og ↻ ved siden av henter på nytt.

## Prognose i Tog-fanen («Grønn bølge»)
Over stasjonstabellen kan du velge **Grønn bølge** (standard) eller **TOPAS**. Grønn bølge regner fra siste faktiske passering:
- Mellom stasjonene brukes planlagt kjøretid.
- Er du forsinket, bortfaller kryssingene: der toget stopper, regnes 1 min opphold, og der det kjører forbi, 0 min.
- Toget går aldri før rutetid fra en stasjon der det står etter planen (kryssing eller stopp), også når TOPAS sier at det kjører forbi. Kommer du tidlig til en oppsatt kryssing, står du til rutetid.

Kursiv tid og avvik på stasjonene foran deg er prognosen. Over tabellen står når du er framme og hvor du er i rute igjen. Valget huskes.

## Omkjøring (Tog-fanen)
Kjører toget en annen vei enn planlagt (for eksempel gamle Drammenbanen Sandvika–Asker), sorterer TOPAS stasjonene etter plantid og blander inn den andre kjøreveien. Appen merker det: stasjonene du har passert sorteres etter faktisk tid, posisjonen («Ved …») blir den siste stasjonen du faktisk passerte, og stasjoner på den planlagte veien som toget ikke kjørte, listes i en melding over tabellen («Ikke kjørt forbi: …»). Gjelder alle steder dette kan skje.

## Brief før jobb (fra versjon med Briefing.swift)
- **Tog-fanen** viser toget du kjører nå, ellers det neste. Det forrige toget vises bare hvis det er mer enn 24 timer til det neste.
- **Lok:** først sjekkes lokparkering, der hvert lokkort viser toget det er satt opp til (for eksempel «1234-20:36»). Kort som står på et spor (R52–R55) er lok som er der. Kort til høyre for sporene er planlagt parkert der, men har ikke kommet ennå. Da hentes posisjonen fra GTPS («Ikke på Alnabru ennå (planlagt R54) · nå nær Tretten»). Vendingslista (håndskrevne numre via Apple Vision) brukes som kontroll. Svaret vises på Dagsverk og Tog med Kart-knapp. Finner appen ikke loket, står det hvorfor.
- **Vognopptak og ATC:** når vognopptaket for toget ligger på SharePoint, viser Tog lengde, vekt, bremseprosent, bremsegruppe og største hastighet, og regner ut ATC-verdiene (sth, lengde, T, R) fra ATC-tabellen rev. 13.1 (C-70-GEN-0001). Hele tabellen ligger bak «ATC-tabell». Appen ser etter vognopptaket hvert 10. minutt.
- **Lok rundt oppmøtet:** fra 1 t før oppmøtet til 30 min etter leser appen lokparkering (og GTPS) på nytt hver gang du åpner den, så lenge lokene ikke står på et spor på Alnabru. Den gjør det også hvert 10. minutt mens appen er åpen. Under lokboksen står når lokparkering sist ble lest, og en knapp for å hente på nytt. Lokparkering lastes alltid på nytt før den leses, så gamle kort ikke blir brukt.
- **FIDO og GTPS** åpner på neste tog/lok når appen kommer fram etter mer enn 30 minutter, med mindre du selv har gått et annet sted.
- **ATC-tabell ved vognopptaket:** når du åpner et vognopptak (PDF) i SharePoint-fanen, kommer ATC-tabellen i et ark under PDF-en. Øverst står verdiene regnet ut for toget (tognummeret i filnavnet), deretter T, R og løslokomotiv. Dra arket opp eller ned. PDF-en kan brukes mens arket er lavt. Lukker du arket, får du det tilbake under Mer (⋯) → ATC-tabell.
- **Sirkulærer:** et oransje banner på Dagsverk og Tog når du har sirkulærer som må kvitteres. Banneret åpner Ordrekontroll i TOPAS, der du leser og kvitterer selv.
- **TPO:** ramme vises med navn og tid. Ledige tjenester hentes 31 dager fram og vises i en kalender sammen med dagsverkene dine og private avtaler fra Almanakk. Almanakk deler dem gjennom den delte nøkkelringen `58JTXHRBED.no.sparhell.almanakk.shared`, se `Jobb.entitlements` og steget i workflowen. Kalenderen viser om en tjeneste passer, krasjer eller gir under 11 timer hvile.

## Kollegaer og Kontakter
- **I Dagsverk** står kollegaene som infolinjer ved riktig tog, for eksempel «Du tar over fra …» før toget og «… tar over etter deg på Alnabru» etter. Trykk på navnet for å ringe. Nummeret kommer fra telefonlista.
- **Kontakter:** *Mer → Synk kolleger til Kontakter* legger alle i telefonlista inn i Kontakter som «Fornavn CN Etternavn» (firma CargoNet, stilling «Lokfører, depot», gruppe «CargoNet»). Første gang spør iOS om tilgang. Etter det synkes det av seg selv hver gang telefonlista hentes på nytt.
  - Kontakter du har lagret selv med samme nummer, endres ikke.
  - Ingen kontakter slettes.

## Alarm
Alarmfunksjonen er fjernet (30.11.2026). Appen sletter alarmer den har satt tidligere når den åpnes.

## FIDO og GTPS
- **FIDO:** trykker du på FIDO-fanen mens du står i den, åpnes ruta for toget ditt (ikke startsiden med skiftemodus). Togfeltet i «Hent rute» fylles med toget ditt, og «I dag»/«I morgen» velges etter dagen toget går. Skriver du selv i feltet, lar appen det være.
- **GTPS:** hver gang du åpner GTPS-fanen, sentreres kartet på hvor loket er nå, med zoom som viser hele regionen (omtrent som Egersund–Flekkefjord). Knappen for å tilpasse kartet gjør det samme.

## Innstillinger (egen side nederst i menyen)
- **Sider i menyen:** dra for å endre rekkefølgen, og slå av for å skjule. Sirkulærer er skjult som standard, så menyen har like mange sider som før.
- **Tog: vis fra FIDO ved stasjonene:** K+ (på som standard), ubetjent stasjon (△) og antall kunngjøringer (av som standard). Leses fra ruta i FIDO-fanen for toget ditt. Under bryterne står når FIDO sist ble lest og hva som ble funnet.
- **Koder og telefonnumre:** samme ark som fra Dagsverk.

## Tog: ankomst og opphold
Står toget på en stasjon med oppsatt opphold (kryssing), regnes avgangen ikke som gått før TOPAS viser en avgangstid senere enn ankomsten. Prognosen går derfor fra rutetid. I Avv-kolonnen står avviket ved ankomst med liten skrift over avviket ved avgang, for eksempel +5 inn og 0 ut.
Der du tar over, står et lite ▶ ved stasjonen. Under den står huskelinja «Nye togdata lagt inn» med en avkrysningsboks. Krysser du av, blir den til et lite «✓ data» ved stasjonsnavnet.

Der toget står minst 1 minutt (kryssing, mannskapsbytte o.l.), står ankomsttiden med liten skrift over avgangstiden i Plan- og Fakt.-kolonnen, og under stasjonsnavnet står for eksempel «20 min opphold · ank. 14:04».

## TPO
- **Linja «Hentet …» øverst** kan trykkes: da åpnes innloggingen i TPO, og appen henter ferske data med en gang du er innlogget. Er dataene over 12 timer gamle, står det «Hent nå» i oransje. Appen prøver også å hente nytt hver gang den åpnes, så lenge du fortsatt er innlogget.
- **Endret i TPO – stemmer ikke med jobbkalenderen:** trykk Sett (eller sveip) når du har sett et avvik, så forsvinner det. Tider innen 20 min regnes som like. Et delt dagsverk som ligger som én lang hendelse i kalenderen, regnes som riktig. Sammenligner dagsverkene i TPO med kalenderen i Almanakk som har «jobb» i navnet, for dagene Almanakk har hentet (omtrent en måned fram). Viser nye tjenester, endrede tider og dager der TPO sier fri, men kalenderen har jobb. Nye avvik gir et varsel på telefonen.
- **Varsler og henvendelser:** varslene fra TPO, med «Innvilget» eller «Avslått» der teksten sier det. Nye svar gir et varsel på telefonen.
- **Ledige tjenester:** de neste ledige tjenestene står rett i lista, med om de passer, krasjer eller gir for kort hvile. Kalenderen under har samme oppsett som Almanakk (månedsnavn med rødt år, CW-ukenummer, bånd for flerdagshendelser, prikker med titler). Den viser dagsverkene dine, ledige tjenester og de private avtalene fra Almanakk. Trykk på en dag for detaljene. Med kalenderknappen øverst velger du hvilke kalendere som vises (dine dagsverk, ledige tjenester og hver kalender fra Almanakk). Valget huskes.
- **Ramme og andres dagsverk:** under «På jobb», som før.

## SharePoint: Vognopptak i dag
«Dine tog» fylles automatisk med togene dine fra Dagsverk (dagens og de neste), så 1234 står der når det er toget ditt i dag.

## Innlogginger
Appen husker brukernavn og passord du logger inn med på sidene i appen (TPO, TOPAS, Microsoft for FIDO/SharePoint, GTPS, lokparkering), og fyller dem inn og logger inn selv neste gang siden ber om det. Gjelder for eksempel når TPO har logget deg ut. Microsofts «Vil du forbli pålogget?» besvares med Ja. Feiler en automatisk innlogging, prøver appen ikke igjen på 2 minutter. Alt ligger bare i nøkkelringen på telefonen (`Innlogging.swift`, `Scripts/innlogging.js`). Under Innstillinger → Innlogginger kan du slå av automatisk innlogging og glemme en innlogging.

## Deling med kolleger og personvern (0.2)
- Jobb har ingen server og ingen kobling til Tors data. Unntaket er krasjrapporter (fra 01.12.2026): bare stakkspor og telefonmodell, ingen innhold, sendes til Tors Supabase-tabell `krasjrapporter`. Alt hentes med innloggingen til den som bruker appen, og lagres bare på telefonen. Kolleger kan bruke den med sin egen innlogging.
- Telefonlisten (`telefonliste.txt`) og TPO-kopien (`tpo.json`) er tatt ut av iCloud-sikkerhetskopien og kryptert når telefonen er låst (filbeskyttelse «complete unless open»). Innlogginger og koder ligger i nøkkelringen med «bare denne enheten».
- Innstillinger → Personvern → «Slett alt på denne telefonen» fjerner telefonliste, TPO-kopi, innlogginger, innstillinger og innloggingen på jobbsidene.
- Synk av kolleger til Kontakter (av som standard) legger numrene i Kontakter-appen, som kan synkes til iCloud. Det er det eneste som forlater telefonen, og bare hvis du slår det på.
- Alnabru-funksjonene (lokparkering, «I rute til stammen», parkering når siste tog ender på Alnabru) styres av hvor togene starter og slutter, ikke av stasjoneringsstedet. De virker derfor også for kolleger fra for eksempel Kristiansand som kjører til Alnabru, overnatter og starter derfra neste dag.
- Til kolleger: TestFlight med eksterne testere krever at Apple godkjenner første bygg (Beta App Review).
