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

## Data
Alt lagres i `vaner.json` i appens private mappe på telefonen, uten innlogging og uten nett.
Fila er med i Androids automatiske sikkerhetskopi til Google-kontoen.
