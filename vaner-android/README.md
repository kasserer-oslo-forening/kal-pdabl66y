# Vaner – Android

Habittracker for Elisabeth, i stedet for Fabulous. Native Android-app (Kotlin + Jetpack Compose, Material 3).
Skissene ligger i Claude Design: «Vaner – habittracker for Elisabeth (Android-skisse)».

- Pakkenavn: `no.sparhell.vaner` (kan ikke endres etter at appen er laget i Play Console)
- Workflow: `.github/workflows/vaner-android.yml` bygger en signert AAB-fil og legger den ut som releasen `vaner-android`:
  https://github.com/torsparhell/kal-pdabl66y/releases/download/vaner-android/Vaner.aab
- Distribusjon: Google Play Console → Intern testing (Elisabeth som tester). Ikke offentlig i Play-butikken.
- Automatisk opplasting: når hemmeligheten `PLAY_SERVICE_ACCOUNT_JSON` finnes, sender workflowen hvert bygg rett til Intern testing
  (som TestFlight). Den er JSON-nøkkelen til en tjenestekonto i Google Cloud med Google Play Android Developer API slått på,
  invitert i Play Console → Brukere og tillatelser med «Gi ut apper til testspor» for Vaner.
  Første versjon må lastes opp for hånd i Play Console. Uten hemmeligheten lages bare releasen.
  Hemmeligheten ble lagt inn og tjenestekontoen invitert i Play Console 30.11.2026.
- Signering: opplastingsnøkkelen i hemmelighetene `ANDROID_KEYSTORE_B64` og `ANDROID_KEYSTORE_PASSWORD` (samme som Hjem, alias `hjem`).
  Google Play signerer selve appen (Play App Signing).
- Versjonskoden settes fra `github.run_number`, så hver bygging kan lastes opp som en ny versjon. Endre `versionName` ved en ny versjon.
- `targetSdk` 36: Google Play krever Android 16 (API 36) for nye apper fra 31.08.2026.

## Funksjoner (0.1)
- **I dag:** vanene gruppert i morgen, dag og kveld, ukestripe med ringer, fremdrift. Trykk på ukedagen for å krysse av bakover i tid.
  Hold inne en vane for å hoppe over eller nullstille.
- **Vane:** rekke, beste rekke, andel denne måneden, månedskalender (trykk = gjort, hold = hoppet over), «hvorfor».
- **Ny / rediger vane:** ikon og farge, hver dag / bestemte dager / X ganger i uka, tid på dagen, kryss av eller tell opp (f.eks. 8 glass), påminnelse.
- **Statistikk:** uke, måned og år, og per vane.
- **Påminnelser:** kommer bare hvis vanen ikke er gjort, med knappen «Gjort» (eller «+1») rett i varselet.

## Konto (fra 0.2)
- Første gang lager hun en konto med e-post og passord (minst 8 tegn). Uten innlogging vises ingen vaner.
- Kontoen lages av Edge-funksjonen `vaner-konto` (kode i `supabase/vaner-konto/`), som bekrefter e-posten automatisk
  (Supabase sender ingen e-post). Høyst 10 Vaner-kontoer.
- **Glemt passord:** Hun får en gjenopprettingskode (XXXX-XXXX-XXXX-XXXX) når kontoen lages, og en ny hver gang den brukes.
  Med koden velger hun nytt passord i appen («Glemt passordet?»). Bare en SHA-256-hash lagres. 5 feil gir en times sperre.
  Har hun mistet koden også, kan Claude sette nytt passord direkte i databasen (auth.users) når Tor ber om det.
- Innstillinger viser «Logget inn som …», og har Bytt passord, Ny gjenopprettingskode og Logg ut.
- Vanene lagres i tabellen `vaner_data` (én rad per bruker, hele JSON-en) med radtilgang låst til `auth.uid()`.
  **Unntak fra `owner_all`:** heller ikke Tors innlogging kan lese den. Oppsettet står i `supabase/vaner.sql`.
- Telefonen har en kopi (`vaner-<bruker-id>.json`), så appen virker uten nett. Endringer sendes opp 1,5 s etter siste trykk.
  Ved oppstart hentes kontoens versjon hvis den er nyere. Ulagrede endringer på telefonen vinner.
  Vaner laget før 0.2 (`vaner.json`) flyttes til kontoen ved første innlogging.
- Ved utlogging slettes vanene fra telefonen (de ligger i kontoen). Androids sikkerhetskopi er slått av.

## Ønsker (fra 0.2)
- Knappen **«Ønske»** øverst på hovedskjermene (og ikonet i verktøylinja på vane- og redigeringsskjermen) tar skjermbilde av
  der hun er, og åpner et ark der hun skriver ønsket. Skjermbildet kan slås av.
- Lagres i `vaner_tilbakemeldinger` (tekst, skjermbilde som base64-JPEG, skjermnavn, appversjon, status, svar).
- En planlagt Claude-kjøring behandler nye ønsker, bygger ny versjon og skriver `svar` + `status`
  (`ny`, `under_arbeid`, `ferdig`, `spurt`, `avvist`). Svaret vises som dialog når hun åpner appen, og under Innstillinger → Dine ønsker.

