# Jobb for Android

Android-versjonen av Jobb (iPhone-appen ligger i `jobb-ios/`). Startet 01.12.2026, bygges i små steg.

- Pakkenavn: `no.sparhell.jobb`. Kotlin + Jetpack Compose (Material 3) med ett WebView per side.
- **Skriptene deles med iPhone-appen:** `app/build.gradle.kts` henter dem rett fra `jobb-ios/Jobb/Scripts` som assets.
  En bro gir skriptene `window.webkit.messageHandlers.jobb.postMessage`, så de samme JS-filene virker på begge.
- Bygges av `.github/workflows/jobb-android.yml` (også når skriptene endres) og legges ut som GitHub-release `jobb-android`:
  https://github.com/torsparhell/kal-pdabl66y/releases/download/jobb-android/Jobb.apk
- Signeres med samme nøkkel som Hjem (`ANDROID_KEYSTORE_B64`, alias `hjem`).
- Interne adresser, tognumre og navn skal aldri inn i koden (repoet er offentlig).

## Steg
1. ✅ Faner (Dagsverk, Tog, FIDO, TPO + Mer: SharePoint, GTPS, Lok, Sirkulærer), delt innlogging, skriptene lagt inn.
2. ✅ Innstillinger (under Mer): interne adresser, innlogginger som huskes og fylles inn, «Slett alt». Alt lagres kryptert (Android Keystore) bare på telefonen, så hver person har sin egen «bruker».
3. Meldinger fra skriptene (neste tog, lok, vognopptak, skifting/parkering).
4. Koder og telefonnumre, skjemaet «Lok til stamme», TPO-varsler.
5. Widget for neste tog.
