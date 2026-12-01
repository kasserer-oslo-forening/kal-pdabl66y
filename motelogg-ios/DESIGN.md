# Design – Referat

> Les først `design/IOS-DESIGNREGLER.md` (felles for alle iOS-appene) og designreglene i `CLAUDE.md`. Denne fila har beslutninger bare for denne appen. Endre ikke noe som står her uten at Tor har bedt om det. Før endringer i `design/ENDRINGSLOGG.md`.

**Farge:** rød (opptak).

## Vedtatt (Tor 30.11.2026)
- **Språkmodellen skal kunne velges raskt øverst**, som på nettappen (meny øverst i opptaket og i sammendraget).
- **Stopp-knappen skal ikke ligge der tommelen hviler.** Tor tar notater med tastaturet under opptak og vil ikke stoppe ved et uhell. Stopp ligger øverst i søylen, og stopp krever et bevisst trykk (bekreftelse eller trykk-og-hold). Notat- og spørsmålsknappene ligger nederst.
- Live Activity i Dynamic Island og på låseskjermen mens opptaket går.
- Haptikk ved start og stopp.
- Transkripsjonen følger bunnen bare når du allerede er der; ellers vises «Ny tekst ↓».
- Tilbake skal alltid virke; opptaket fortsetter i bakgrunnen.
- Indre skjerm: opptakene til venstre, opptaket til høyre med sammendraget øverst.

## Bestilt av Tor 1.12.2026 – ikke bygget ennå (Referat-chatten gjør det)
**Les tidligere referater mens du tar opp.** Tor vil kunne gå tilbake til lista og lese referater fra tidligere møter mens et opptak går.
1. Flytt opptakeren (`Recorder`) ut av `RecordView` og opp på appnivå (eies av appen/`SessionStore`, ikke av skjermen), så opptaket lever videre når du forlater opptaksskjermen.
2. Fjern `navigationBarBackButtonHidden(rec.isRecording)`: tilbake og sveip fra venstre kant skal alltid virke, som i Taleopptak.
3. Mens et opptak går: øverst i lista en rød rad «● Opptak pågår 12:34» som tar deg tilbake til opptaket. Live Activity i Dynamic Island finnes allerede.
4. Indre skjerm: fjern sperren som hindrer å velge et annet opptak mens det tas opp (`guard store.activeRecordingId == nil` i `lenke(_:)` i `ContentView`). Opptaket fortsetter, og den røde raden tar deg tilbake.
5. Stopp krever fortsatt bekreftelse og ligger øverst i søylen. Notater skrives fortsatt i opptaksskjermen.
6. Test spesielt: opptak i bakgrunnen, låst skjerm, køen uten nett, og at ingen lyd går tapt når du bytter skjerm. Før endringen i `design/ENDRINGSLOGG.md`.
