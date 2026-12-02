# Brev-lytter

Holder en åpen forbindelse (IMAP IDLE) til hver innboks som har «Ekte push» på i Brev. I det øyeblikket
en e-post kommer, vekker den Edge-funksjonen `brev-push`, som kjører reglene og sender varselet.
Cron-jobben hvert minutt går videre som reserve, så ingenting stopper hvis lytteren er nede.

## Home Assistant
1. Innstillinger → Tillegg → Tilleggsbutikk → ⋮ → Arkiver → legg til `https://github.com/torsparhell/kal-pdabl66y`.
2. Installer «Brev-lytter», lim inn nøkkelen i Konfigurasjon → `nokkel`, og start den. Slå på «Start ved oppstart» og «Vaktbikkje».
3. Loggen skal vise «… lytter» for hver konto.

Nøkkelen ligger i Supabase Vault som `brev_lytter` (be Claude hente den). Den er ikke den samme som cron-nøkkelen.

## Hjemmeserver / Windows (Docker)
```
docker build -t brev-lytter brev-lytter
docker run -d --restart unless-stopped -e BREV_LYTTER_NOKKEL=<nøkkel> --name brev-lytter brev-lytter
```
Eller uten Docker: `BREV_LYTTER_NOKKEL=<nøkkel> node brev-lytter/lytter.mjs` (Node 18 eller nyere).

Kjør bare én lytter om gangen. To lyttere gir ikke doble varsler (brev-push kjører én om gangen), men dobbelt så mange innlogginger.

## Varsel når lytteren er nede (0.2.0)
Lytteren sender livstegn hvert 5. minutt (`brev_lytter_puls`). Edge-funksjonen `brev-vakt` (cron hvert 5. minutt)
sender deg ett varsel hvis livstegnet uteblir i 15 minutter, eller hvis en innboks har vært uten forbindelse i over
5 minutter – med grunnen – og ett varsel når alt virker igjen. E-post kommer uansett via brev-push hvert minutt.
