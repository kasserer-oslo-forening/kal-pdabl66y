# Kvalitetssjekk før en ny Vaner-versjon (fast regel fra Tor 03.12.2026)

Tor: «Før du pusher en ny oppdatering til Vaner, skal du alltid teste det bedre. Heller fire ganger så mange tokens
enn at enkle oppgaver glipper.» Gjelder alle chatter og byggejobben `vaner-claude` (agent/oppgave.md).

Bakgrunn: 0.6.6 viste rutinene, men det fantes ingen måte å legge vaner i en rutine for den som ikke hadde vaner fra før.
Koden «fantes», men ingen sjekket om Elisabeth faktisk kunne bruke den fra start til slutt.

## 1. Før du skriver kode: hva er bestillingen?
Skriv ned (i svaret eller commit-meldingen) med egne ord:
- **Hva skal hun kunne gjøre?** Som en setning: «Elisabeth kan … ved å trykke … og så ser hun …».
- **Hva er ikke sagt, men må være på plass for at det skal virke?** Gå gjennom spørsmålene:
  - Hvordan kommer hun dit? Hvilken knapp, på hvilken skjerm? Finnes den knappen allerede?
  - Hva om hun ikke har noe fra før (ingen vaner, ingen rutiner, første gang)?
  - Hva om hun har mye (mange vaner, lange navn)?
  - Blir det lagret etter at appen lukkes, og synket til den andre telefonen (`Flett`)?
  - Påminnelser: planlegges, flyttes og fjernes de?
  - Kan hun angre, endre og slette det hun har laget?
  - Hva skjer med det som fantes fra før (gamle data, gamle versjoner av appen)?

## 2. Mens du bygger
- Følg hele veien i koden fra appstart til funksjonen: at skjermen faktisk kalles fra navigasjonen (`MainActivity.kt`),
  at knappen er synlig (ikke bare i en tilstand hun aldri havner i), og at det som lagres faktisk leses inn igjen.
- Endre ikke etablert design hun ikke har bedt om.

## 3. Funksjonstest – obligatorisk
- Hver ny funksjon og hver feilretting får minst én test i `app/src/test/java/no/sparhell/vaner/Funksjonstester.kt`
  som **trykker seg gjennom appen fra start** (`VanerApp()`) slik hun gjør, og sjekker **både** det hun ser på skjermen
  **og** at det er lagret riktig (`Lager.data`). Test også tomtilstanden (ingen data) når den er relevant.
- Bare oppdiktede data. Ingen nett, ingen database.
- Testene kjøres som sperre i `.github/workflows/vaner-android.yml` før hvert bygg. Feiler én, kommer ingen versjon ut.
  **Fjern eller svekk aldri en test for å få et bygg gjennom.** Er testen feil, rett den og si fra hvorfor.

## 4. Prøv på en testgren før main
Det finnes ingen Android SDK i chat-maskinen, så testene kjøres på GitHub:
1. Push til en gren `vaner-test/<kort-navn>` (kjører testene og bygget, men sender ingenting til Play).
2. Sett en `send_later`-påminnelse (ca. 10 min) og avslutt svaret. Sjekk kjøringen via API-et (se BYGG.md).
3. Grønt: legg endringen på `main` (rebase/fast-forward) og push. Rødt: les feilannotasjonene/testrapporten, rett, prøv igjen.
   Etter tre mislykkede forsøk på samme feil: stopp og si fra til Tor.

Byggejobben `vaner-claude` kan ikke pushe grener; den kjører testene lokalt (`gradle :app:testDebugUnitTest --tests
"no.sparhell.vaner.Funksjonstester"`), og sperren i main-bygget stopper resten.

## 5. Sluttkontroll – svar ærlig på hvert spørsmål før main
Skriv svarene kort i commit-meldingen under «Sjekket:».
1. Har jeg laget det jeg faktisk ble bedt om – ikke noe i nærheten?
2. Finnes det i appen, og hvordan kommer hun dit (trykk for trykk)?
3. Virker det – hvilken test viser det, og er den grønn?
4. Virker det også uten data, etter omstart og på den andre telefonen?
5. Er det noe som ikke er sagt, som gjør at det ikke vil virke for henne?
6. Er `versionName` økt, `patchnotes.json` oppdatert, og stemmer patchnotes med det hun faktisk kan se?
7. Har jeg endret noe hun ikke ba om?

Er svaret «vet ikke» på noen av dem: finn ut av det før du pusher til main.

## 6. Etter at versjonen er i Play
Sett `vaner_oppsett.siste_versjon` når bygget er i Play (gjelder manuelle push). Fortell aldri Elisabeth om
nye funksjoner før de er installert hos henne.
