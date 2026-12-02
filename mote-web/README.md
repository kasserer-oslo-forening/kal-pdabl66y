# Møter – artefakten

`artefakt.html` er kilden til artefakten «Møter» på claude.ai (claude.ai/artifact/EgYcfrGUB6pGZi5CY688ns). Den publiseres med Claude, ikke via GitHub Pages.

Artefakten skal ha de samme funksjonene som iPhone- og Mac-appen (Tor 2.12.2026): saksliste med standpunkt, notater, dokumenter, referat under saken og opptak knyttet til saken. Den bruker Supabase-koblingen «Supabase uten masing» og de samme tabellene (`mote_moter`, `mote_saker`, `mote_dokumenter`, `referat_sessions`).

Et opptak hører til en sak når det har `sak_id`, eller når det har en «SAK <nr>: <tittel>»-markering (fra «Vi er her» / «Ta opp denne saken»). Referatet deles per sak med linjer som starter med «Sak <nr> …» under PER SAK.

Publiser aldri artefakten mens Tor tar opp med den.

**Visning (Tor 2.12.2026):** Øverst i møtelista velger du Automatisk, Mobil eller Mac. Mac viser møtelista som sidemeny til venstre og møtet til høyre, som Mac-appen. Mobil viser én ting om gangen, som iPhone-appen. Automatisk velger Mac når vinduet er minst 900 punkter bredt. Valget huskes i nettleseren.
