# Design – Almanakk

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** blå (`#2173F2`), årstallet i rødt.

## Vedtatt (Tor 30.11.2026)
- **«+» (ny hendelse) nederst i søylen**, der tommelen hviler. Søk øverst.
- «I dag», Kalendere og visning nederst i søylen sammen med «+».
- Ukenummer som tall, norske ukedager som én bokstav (M T O T F L S). Aldri «CW».
- Månedsnavnet lavere (ca. 22 pt), ikke 34 pt.
- Innstillinger ligger i Kalendere-arket, ikke som egen knapp.
- Indre skjerm: måned på venstre halvdel og dagen på høyre, delt ved bretten.
- Trykk på dag gir trykkmarkering og valg-haptikk. Ny hendelse åpnes direkte, uten fast pause mellom ark.
- Kalendermodulen er delt med Brev; endringer der gjøres i begge (helst som felles pakke).

- **Bånd** (Tor 1.12.2026): heldags, flerdags og hendelser med klokkeslett som går over midnatt (nattevakter) vises som ett bånd med navnet én gang. Hendelser innen én dag er prikk + tekst.
- **Hendelseskortet** (Tor 2.12.2026, skisse B): forrige hendelse øverst og neste nederst som dempede rader med klokkeslett og kalenderfarge (som i dagsbolken), hendelsen uthevet i midten, og under den fire like knapper med ikon og tekst: Rediger, Dupliser, Del, Slett (rød, med bekreftelse). Ingen tilbakeknapp og ingen «…»-meny når kortet er et ark – sveip ned eller trykk på kalenderen. Trykk på et felt endrer det.
- **Dupliser** (Tor 2.12.2026): ark med stor månedskalender, store piler for å bla måneder, prikker for hendelsene du har, flervalg av dager. Samme klokkeslett som originalen. Ingen snarveiknapper («i morgen», «om en uke»).

## Mac (Tor 2.12.2026)
- Egen Mac-utgave i `almanakk-mac/` med samme bundle-ID. Samme regler for bånd, farger og ukenummer som på iPhone.
- Mac-oppsett som Fantastical/Kalender: sidemeny (minikalender, sett, kalendere), kalenderen i midten, panel til høyre, verktøylinje med ‹ I dag › og Dag/Uke/Måned.
- Innstillinger og kalendersett synkes mellom iPhone og Mac via Supabase (`almanakk_oppsett`). På iPhone: Innstillinger → Synk med Mac.
- Møteforslag (Tor 2.12.2026): som Doodle, med svarside på GitHub Pages (`almanakk/forslag/`), «Holdt av»-hendelser og «Velg» som lager møtet. Mac først; iPhone kommer.
- Vedlegg og møtenotater (Tor 2.12.2026): som i Google Kalender (Google-dokument i Disk, lagt ved hendelsen).
