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
- **Rutiner (0.5):** en rutine har navn, klokkeslett og en samling vaner (f.eks. «Morgenrutine kl. 07:00»). Lages og endres øverst
  i Vaner-fanen. En vane kan bare være med i én rutine. På I dag vises rutinene først (sortert etter tid) med vanene samlet under seg;
  resten vises i morgen, dag og kveld som før. Én påminnelse per rutine, bare hvis noe i den ikke er gjort. Lagres i kontoen (`rutiner` i JSON-en).
- **Påminnelser:** kommer bare hvis vanen ikke er gjort, med knappen «Gjort» (eller «+1») rett i varselet.

## Konto
- Første gang lager hun en konto med e-post og passord (minst 8 tegn). Uten innlogging vises ingen vaner.
- Kontoen lages av Edge-funksjonen `vaner-konto` (kode i `supabase/vaner-konto/`), som bekrefter e-posten automatisk
  (Supabase sender ingen e-post). Høyst 10 Vaner-kontoer (`vaner_kontoer`).
- **Glemt passord: bestilles via Claude.** Claude setter et midlertidig passord og `user_metadata.bytt_passord = true`:
  `update auth.users set encrypted_password = crypt('<midlertidig>', gen_salt('bf')), raw_user_meta_data = coalesce(raw_user_meta_data,'{}') || '{"bytt_passord": true}' where email = '<e-post>';`
  Når hun logger inn med det, må hun velge nytt passord før hun kommer videre.
- Innstillinger viser «Logget inn som …», og har Bytt passord og Logg ut.
- Vanene lagres i `vaner_data` (én rad per bruker, hele JSON-en) med radtilgang låst til `auth.uid()`.
  **Unntak fra `owner_all`:** heller ikke Tors innlogging kan lese den.
- **Brannmur mot Tors data:** Vaner-kontoer er ikke `is_owner()`, så alle Tors tabeller er stengt for dem.
  `budsjett.snitt12` er tatt fra `authenticated` (30.11.2026). Edge-funksjonene `hjem` og `budsjett` sjekker eier selv.
- Telefonen har en kopi (`vaner-<bruker-id>.json`), så appen virker uten nett. Endringer sendes opp 1,5 s etter siste trykk.
  Ved oppstart hentes kontoens versjon hvis den er nyere. Ulagrede endringer på telefonen vinner.
- Ved utlogging slettes vanene fra telefonen (de ligger i kontoen). Androids sikkerhetskopi er slått av.

## Ny versjon og hva som er nytt (fra 0.6)
- Ved oppstart spør appen Google Play (In-App Updates API) om en nyere versjon er klar. Da får Claude-knappen en rød prikk,
  og et trykk viser boblen «Din nye versjon av Vaner er klar!» med Last ned (åpner Play Butikk), Åpne chatten og Lukk
  (lukk = ingen prikk for den versjonen).
- Første åpning etter en oppdatering viser boblen «Ny versjon installert» under Claude-knappen. Den kan lukkes med X eller sveipes bort.
  Trykk åpner «Hva er nytt» med «Ikke vis dette igjen». I Innstillinger kan boblen slås av og på, og alle endringer vises under «Hva er nytt i Vaner».
- Teksten ligger i `app/src/main/assets/patchnotes.json`. **Hver ny versjon skal ha en oppføring der** (byggejobben gjør det, se `agent/oppgave.md`).

## Claude i appen
- Knappen **«Claude»** øverst på hovedskjermene (og ikonet i verktøylinja på vane- og redigeringsskjermen) tar skjermbilde av
  der hun er og åpner en chat som ligner Claude-appen: hennes meldinger i bobler til høyre, Claudes svar til venstre, skrivefelt nederst
  med skjermbildet som vedlegg (kan fjernes). Ikonet er et generisk «gnist»-ikon (AutoAwesome), ikke Anthropics logo.
- Meldingene ligger i `vaner_meldinger` (rolle `bruker`/`claude`, tekst, skjermbilde som base64-JPEG, skjermnavn, appversjon,
  `status` `ny`/`behandlet` på hennes meldinger, `lest` på Claudes svar). Appen kan bare skrive `rolle = 'bruker'`.
- **Live-svar (fra 0.4):** Rett etter at en melding er sendt, kaller appen Edge-funksjonen `vaner-claude` (kode i `supabase/vaner-claude/`),
  som spør Claude (Anthropic API, modell `claude-sonnet-5-5`) og lagrer svaret i chatten med en gang. Nøkkelen ligger i Supabase-hemmeligheten
  `ANTHROPIC_API_KEY` (Tor), aldri i appen. Høyst 80 svar per døgn. 
  Svarer Claude at noe skal bygges, står meldingen igjen som `ny` med en kort beskrivelse i `oppgave`; ellers settes den til `behandlet`.
- **Byggejobben (fra 30.11.2026):** Svarer live-Claude at noe skal bygges (eller live-svaret feiler), starter `vaner-claude`
  workflowen `.github/workflows/vaner-claude.yml` (Supabase-hemmeligheten `GITHUB_DISPATCH_TOKEN`: fint-gradert GitHub-token med bare
  «Actions: Read and write» på dette repoet). Den kjører Claude Code i GitHub Actions på Tors abonnement (GitHub-hemmeligheten
  `CLAUDE_CODE_OAUTH_TOKEN`, laget med `claude setup-token`, varer ett år) med oppgaven i `agent/oppgave.md`.
  Claude bygger endringen, starter «Vaner Android → AAB» med `agent/bygg.sh` og skriver i chatten når den er klar.
  Er ingenting ventende, stopper jobben etter noen sekunder uten å starte Claude. Den gamle timevise planlagte oppgaven er erstattet.
  - Jobben har ingen Supabase-nøkkel. Den logger inn i Edge-funksjonen `vaner-agent` (kode i `supabase/vaner-agent/`, verify_jwt = false)
    med GitHubs OIDC-token (sjekker repo-id, `main` og workflowen) og får en engangsnøkkel for 3 timer. Den gir bare tilgang til
    Vaner-chatten, `vaner_data` for Vaner-kontoer, en linje i ctx `p-vaner`, godkjenningsoppgaver i gjørelista og beskrivelsen av appen.
  - «Det appen har nå» i live-svaret ligger i `vaner_oppsett` (nøkkel `det_appen_har`) og oppdateres av byggejobben.
  - Feiler jobben, eller endrer den noe utenfor `vaner-android/`, legges en oppgave «Godkjenn for Vaner: …» i gjørelista.
  - Endringer i `agent/` og `supabase/` starter ikke Android-bygget.
  **Elisabeth er administrator for Vaner:** alt hun ber om i Vaner gjøres uten at Tor godkjenner det,
  men hun får aldri tilgang til Tors data eller andre apper.
- Appen sjekker hvert kvarter (WorkManager) og gir varselet «Claude har svart». Prikk på knappen når det finnes uleste svar.


## Synk og sikkerhet (0.6.1)
- **Bare Elisabeth kan sende ønsker til Claude** (Tor 30.11.2026). Bruker-id-ene står i `vaner_oppsett` → `onske_brukere`.
  Radtilgangen på `vaner_meldinger` og Edge-funksjonen `vaner-agent` slipper bare dem gjennom. Andre Vaner-kontoer kan bruke appen, men ikke chatten.
- **Lagring uten nett:** Endringer lagres alltid på telefonen først. WorkManager (`SkySynk`) sender dem til kontoen så snart det er nett, også når appen er lukket.
- **To telefoner:** Har den andre telefonen lagret noe siden sist, slås endringene sammen per vane, per rutine og per dag mot sist felles versjon
  (`vaner-<id>.grunnlag.json`). Endrer begge telefonene det samme, vinner telefonen som lagrer sist. Ingenting vises for Elisabeth.

## Invitasjonskode, tidsstempler og sikker byggejobb (0.6.2, 01.12.2026)
- **Ny konto krever invitasjonskoden fra Tor.** Hashen ligger i `vaner_oppsett.invitasjonskode_sha256`. Ny kode: Claude lager en og legger inn hashen. Testkontoene er slettet.
- **To telefoner:** hver vane, rutine og dag har et tidsstempel (`tider` i JSON-en). Har begge telefonene endret det samme, vinner den nyeste endringen.
- **Byggejobben («Vaner → Claude») er delt i to:** Claude jobber uten skrivetilgang og leverer en patch. Neste jobb (uten Claude) pusher bare hvis patchen holder seg innenfor `vaner-android/` (ikke `agent/` eller `supabase/`), bygger og sender svaret til Elisabeth når bygget er grønt. Elisabeth kan fortsatt be om hva som helst i Vaner.
