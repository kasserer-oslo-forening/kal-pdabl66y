# Hjem – Android

Native Android-app (Kotlin + Jetpack Compose, Material 3) for hjem-huben: Elisabeths telefon og e-ink-skjermen på veggen.
Samme data og strekformat for tegninger som iPhone-appen og nettsiden.

- Pakke-ID: `no.sparhell.hjem` · Workflow: `.github/workflows/hjem-android.yml`
- Visninger: Vanlig, Veggskjerm (skjermen holdes på) og E-ink-skjerm (rent svart-hvitt)
- Ikke i Play-butikken. Installeres fra den faste lenken
  https://github.com/torsparhell/kal-pdabl66y/releases/download/hjem-android/Hjem.apk
- Signeres med nøkkelen i GitHub-hemmelighetene `ANDROID_KEYSTORE_B64` og `ANDROID_KEYSTORE_PASSWORD` (alias `hjem`).
  Samme nøkkel må brukes hver gang, ellers må appen avinstalleres før oppdatering. Nøkkelen ligger aldri i repoet.
- Posisjonen for været settes fra iPhone-appen eller nettsiden.
- Hemmelighetene ble lagt inn 29.11.2026.

## Uten nett (0.2)
- Siste lister, beskjeder og posisjon ligger på enheten. Endringer uten nett legges i en kø som sendes når nettet er tilbake.
- Kortet «Uten nett» øverst viser hvor gamle dataene er og hvor mange endringer som venter.
- `allowBackup` er slått av, så innloggingen ikke følger med i Androids sikkerhetskopi.

## Varsler (0.3, 2.12.2026)
- Android har ikke push fra serveren. Appen sjekker i stedet hvert 15. minutt i bakgrunnen (WorkManager) og varsler om nye beskjeder til deg og ting andre har lagt på listene siden sist.
- Slås av og på i Innstillinger. Veggskjerm og e-ink varsler ikke. Android 13+ spør om lov til varsler første gang.
