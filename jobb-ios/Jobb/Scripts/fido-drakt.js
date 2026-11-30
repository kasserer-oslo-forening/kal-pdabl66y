// ==UserScript==
// @name         FIDO-drakt
// @description  Mobilvennlig utseende på FIDO (Bane NOR). Endrer bare utseendet – all henting og lagring skjer i FIDO selv.
// @version      0.8.0
// @match        https://fido.banenor.no/*
// @run-at       document-start
// @noframes
// ==/UserScript==

// Viktig: Dette skriptet sender aldri noe til FIDO, og det trykker aldri på knapper.
// Det legger bare på CSS og setter tastaturtype på tallfelt.

(function () {
  'use strict';
  const KEY = 'fido-drakt-av';
  const off = () => sessionStorage.getItem(KEY) === '1';

  const CSS = `
  /* ---------- generelt: mindre død plass, ingen sidelengs scrolling ---------- */
  html, body { overflow-x: hidden !important; max-width: 100% !important; }
  #wrapper, #container, #tabs, .ruteContainer, .tableContainer { max-width: 100% !important; box-sizing: border-box !important; }
  /* FIDO ber om liggende telefon på smale, stående skjermer: den legger «Roter enheten»
     over ruten og skjuler fanene og skiftlinjen. Drakten er laget for stående format. */
  span#roter, span#roter.snu { display: none !important; }
  #tabs, #skift { display: block !important; }
  #wrapper, #container { width: auto !important; }
  .header2Ombordpersonale #fontsize { display: none !important; }
  #wrapper, #container { padding-top: 0 !important; margin-top: 0 !important; }
  #container { padding-left: 0 !important; padding-right: 0 !important; }
  .margin-5 { margin: 0 !important; }

  /* ---------- toppfelt: én lav linje ---------- */
  #header { height: auto !important; min-height: 0 !important; padding: 2px 8px !important; display: flex !important; align-items: center !important; gap: 8px !important; }
  #header #logo { transform: scale(.6); transform-origin: left center; margin: 0 -40px 0 0 !important; }
  #header #title { display: none !important; }
  #header #clock { position: static !important; font-size: 16px !important; line-height: 1.2 !important; margin: 0 0 0 auto !important; font-variant-numeric: tabular-nums; }
  #header #user { position: static !important; margin: 0 !important; transform: scale(.8); }

  /* ---------- verktøyrad: alltid én rad ---------- */
  .header2Ombordpersonale { display: flex !important; flex-wrap: nowrap !important; align-items: center !important; gap: 4px !important; padding: 4px 6px !important; height: auto !important; min-height: 0 !important; }
  .header2Ombordpersonale > div:not(.knapper) { flex: 1 1 auto !important; min-width: 0 !important; margin: 0 !important; }
  .header2Ombordpersonale .panel, .header2Ombordpersonale .isVisible { margin: 0 !important; padding: 0 !important; border: 0 !important; }
  .ruteTopp { display: flex !important; flex-wrap: nowrap !important; gap: 4px !important; align-items: center !important; overflow-x: auto !important; scrollbar-width: none; padding: 0 !important; margin: 0 !important; }
  .ruteTopp::-webkit-scrollbar { display: none; }
  .ruteTopp > *, .ruteTopp .visKunngjøring > div { margin: 0 !important; float: none !important; flex-shrink: 0 !important; }
  .header2Ombordpersonale input[type=button], .header2Ombordpersonale input[type=submit], .header2Ombordpersonale button, .header2Ombordpersonale .toggler {
    height: 38px !important; min-height: 38px !important; max-height: 38px !important; border-radius: 8px !important; margin: 0 !important; float: none !important;
    font-size: 13px !important; padding-top: 0 !important; padding-bottom: 0 !important; vertical-align: middle !important; }
  .header2Ombordpersonale .searchButton, .header2Ombordpersonale .knapper input { width: 38px !important; min-width: 38px !important; flex-shrink: 0 !important; background-position: center !important; }
  /* tekstknapper i raden (f.eks. «Registrér klar for avgang»): ikon til venstre, tett tekst, ikke kuttet */
  .ruteTopp input[type=button]:not(.visVognopptak):not(.visKunngjoeringer), .ruteTopp button {
    width: auto !important; padding: 0 8px 0 32px !important; background-position: 6px center !important; background-size: 22px auto !important; font-size: 13px !important; white-space: nowrap !important; }
  .header2Ombordpersonale .knapper input { width: 34px !important; min-width: 34px !important; }
  /* «Skjul/Vis vognopptak»: bare ikonet */
  .ruteTopp input.visVognopptak { width: 38px !important; min-width: 38px !important; padding: 0 !important; color: transparent !important; text-indent: -999px; overflow: hidden !important; background-position: center !important; }
  .header2Ombordpersonale .knapper { display: flex !important; flex-wrap: nowrap !important; gap: 4px !important; margin: 0 0 0 auto !important; float: none !important; position: static !important; flex-shrink: 0 !important; }

  /* ---------- toginfo: to linjer ---------- */
  .ruteInfo, .ruteInfo > .block { margin: 0 !important; }
  .ruteInfo > .block { display: flex !important; flex-direction: row !important; flex-wrap: wrap !important; align-items: center !important; gap: 2px 10px !important; padding: 6px 12px 4px !important; }
  .ruteInfo > .block > div:first-child { display: contents !important; }
  .ruteInfo .tognavn { flex: 1 1 100% !important; margin: 0 !important; padding: 0 !important; font-size: 17px !important; font-weight: 700 !important; line-height: 1.25 !important; white-space: nowrap !important; overflow: hidden !important; text-overflow: ellipsis !important; }
  .ruteInfo .tognavn * { display: inline !important; }
  .ruteInfo .togInfo { display: flex !important; flex-wrap: wrap !important; align-items: center !important; gap: 0 !important; font-size: 14px !important; line-height: 1.3 !important; margin: 0 !important; padding: 0 !important; }
  .ruteInfo .togInfo > div { display: inline-flex !important; align-items: center !important; gap: 3px !important; border: 0 !important; padding: 0 !important; margin: 0 !important; float: none !important; }
  .ruteInfo .togInfo > div + div::before { content: '·'; margin: 0 8px; opacity: .6; }
  .ruteInfo .togInfo > div:not(:has(a)) > span:first-child { display: none !important; }
  .ruteInfo .sistOppdatert { position: static !important; float: none !important; display: flex !important; gap: 6px !important; align-items: center !important; font-size: 12px !important; opacity: .75; margin: 0 0 0 auto !important; padding: 0 !important; }
  .ruteInfo .sistOppdatert > div { margin: 0 !important; padding: 0 !important; display: flex !important; align-items: center !important; gap: 4px !important; }
  .ruteInfo .sistOppdatert > div:has(.print) { display: none !important; }
  .ruteInfo .sistOppdatert .pollStatus { width: 10px !important; height: 10px !important; background-size: contain !important; }
  .ruteInfo input[type=text], .ruteInfo input[type=tel] { font-size: 16px !important; height: 34px !important; width: 150px !important; padding: 0 8px !important; border-radius: 8px !important; box-sizing: border-box !important; }
  .ruteInfo input[type=button], .ruteInfo input[type=submit] { height: 34px !important; padding: 0 12px !important; font-size: 14px !important; border-radius: 8px !important; }

  /* ---------- vognopptak ---------- */
  vognopptak { display: block; margin: 0 !important; padding: 0 !important; }
  /* Vognopptaket skjult til du ber om det (knappen «vognopptak» øverst) */
  html:not(.fd-vo) vognopptak, html:not(.fd-vo) #vognopptak { display: none !important; }
  #vognopptak { margin: 0 !important; padding: 2px 10px 6px !important; }
  #vognopptak caption { font-size: 14px !important; font-weight: 700 !important; text-align: left !important; padding: 0 0 2px !important; }
  #rutesegment-table { width: 100% !important; border-collapse: collapse !important; margin: 0 !important; }
  #rutesegment-table th, #rutesegment-table td { padding: 3px 6px !important; font-size: 14px !important; line-height: 1.25 !important; }
  #vognopptak input[type=text], #vognopptak input[type=number], #vognopptak input:not([type]), #vognopptak select {
    font-size: 16px !important; height: 40px !important; min-width: 0 !important; width: 100% !important; max-width: 220px !important;
    padding: 0 8px !important; border-radius: 8px !important; box-sizing: border-box !important; }
  #vognopptak input[type=checkbox] { width: 26px !important; height: 26px !important; }
  #rutesegment-table td img { width: 20px !important; height: 20px !important; }
  #vognopptak .button-group { display: flex !important; flex-wrap: wrap !important; gap: 6px !important; margin: 6px 0 0 !important; }
  #vognopptak .button-group button, #vognopptak button {
    min-height: 42px !important; font-size: 15px !important; font-weight: 700 !important; padding: 0 14px !important; border-radius: 8px !important; flex: 1 1 120px; margin: 0 !important; }

  /* Smal skjerm: tre felt per linje, ledetekst over */
  @media (max-width: 760px) {
    #rutesegment-table thead { display: none !important; }
    #rutesegment-table tbody tr { display: grid !important; grid-template-columns: repeat(3, minmax(0, 1fr)) !important; gap: 4px 8px !important; padding: 4px 0 !important; border-bottom: 1px solid rgba(127,127,127,.3) !important; }
    #rutesegment-table tbody td { display: flex !important; flex-direction: column !important; gap: 0 !important; padding: 0 !important; border: 0 !important; min-width: 0; overflow-wrap: anywhere; }
    #rutesegment-table tbody td { width: auto !important; max-width: none !important; height: auto !important; line-height: 1.25 !important; font-size: 14px !important; }
    #rutesegment-table tbody td::before { content: attr(data-label); display: block; font-size: 11px; line-height: 1.2; font-weight: 600; opacity: .7; white-space: nowrap; }
    #rutesegment-table tbody td:first-child { grid-column: 1 / -1 !important; flex-direction: row !important; align-items: center !important; gap: 8px !important; }
    #vognopptak input[type=text], #vognopptak input[type=number], #vognopptak input:not([type]) { max-width: none !important; }
  }

  /* ---------- rute som liste ---------- */
  .tableContainer { border-top: 2px solid rgba(127,127,127,.45) !important; margin: 6px 0 0 !important; padding-top: 0 !important; overflow-x: hidden !important; overflow-y: visible !important; max-width: 100vw !important; height: auto !important; max-height: none !important; }
  .routeTable { display: block !important; width: 100% !important; border: 0 !important; }
  .routeTable thead { display: none !important; }
  .routeTable tbody { display: block !important; width: 100% !important; height: auto !important; max-height: none !important; overflow: visible !important; }
  .routeTable tbody tr { display: block !important; height: auto !important; max-height: none !important; }
  /* åpnet stasjon: hele raden markeres, ikke cellene hver for seg */
  .routeTable tbody tr.open { background: rgba(127,127,127,.16) !important; }
  .routeTable tbody tr.open > td { background: transparent !important; }
  .routeTable tbody tr > td { border: 0 !important; background: none !important; }
  .routeTable .fd-tom, .routeTable tbody tr.fd-tom, .routeTable tbody tr:has(> td.stasjon) > td.fd-tom { display: none !important; }

  /* én stasjon = én rad (grid, så tiden aldri brytes ned):
     [K+] Stasjon (brytes ved behov) [kunngj.-ikon] [spor] [ank] [avg]
          km · opphold · krysser · merknad                              */
  .routeTable tbody tr:has(> td.stasjon) {
    display: grid !important; grid-template-columns: auto minmax(0, 1fr) auto auto auto auto !important; align-items: center !important;
    column-gap: 0 !important; row-gap: 2px !important; padding: 9px 12px !important; border-bottom: 1px solid rgba(127,127,127,.22) !important; }
  .routeTable tbody tr:has(> td.stasjon) > td { display: block !important; padding: 0 !important; white-space: nowrap; font-size: 13px !important; line-height: 1.3 !important; width: auto !important; min-width: 0 !important; height: auto !important; text-indent: 0 !important; }
  .routeTable tbody tr:has(> td.stasjon) > td.stasjonType { grid-row: 1; grid-column: 1; margin-right: 8px !important; font-size: 14px !important; font-weight: 800 !important; padding: 1px 7px !important; border-radius: 6px; background: #f2b233 !important; color: #1c1300 !important; }
  .routeTable tbody tr:has(> td.stasjon) > td.stasjon { grid-row: 1; grid-column: 2; font-size: 19px !important; font-weight: 700 !important; white-space: normal !important; line-height: 1.2 !important; padding-right: 6px !important; }
  /* holdeplass: kursiv og litt lettere, ikke innrykk */
  .routeTable tbody tr:has(> td.stasjon) > td.stasjon.holdeplass { font-style: italic !important; font-weight: 500 !important; font-size: 18px !important; }
  .routeTable tbody tr:has(> td.stasjon) > td.stasjon * { margin-left: 0 !important; padding-left: 0 !important; text-indent: 0 !important; }
  .routeTable td.stasjon .usynligTekst { position: absolute !important; width: 1px !important; height: 1px !important; overflow: hidden !important; clip: rect(0 0 0 0) !important; }
  /* kunngjøring på stasjonen: bare ikonet, ved navnet */
  .routeTable tbody tr:has(> td.stasjon) > td.kvitterStatus { grid-row: 1; grid-column: 3; margin-right: 8px !important; display: flex !important; align-items: center !important; min-width: 26px !important; max-width: none !important; overflow: visible !important; }
  .routeTable tbody tr:has(> td.stasjon) > td.kvitterStatus img { width: 24px !important; height: auto !important; flex-shrink: 0 !important; }
  .routeTable tbody tr:has(> td.stasjon) > td.spor { grid-row: 1; grid-column: 4; margin-right: 10px !important; font-size: 15px !important; font-weight: 700 !important; padding: 1px 8px !important; border-radius: 6px; border: 1px solid rgba(127,127,127,.5) !important; }
  .routeTable td.spor::before { content: 'spor '; font-size: 12px; font-weight: 400; opacity: .7; }
  .routeTable tbody tr:has(> td.stasjon) > td.ankomst, .routeTable tbody tr:has(> td.stasjon) > td.avgang { grid-row: 1; font-size: 21px !important; font-weight: 700 !important; font-variant-numeric: tabular-nums; line-height: 1.1 !important; text-align: right; }
  .routeTable tbody tr:has(> td.stasjon) > td.ankomst { grid-column: 5; opacity: .85; font-weight: 600 !important; }
  .routeTable tbody tr:has(> td.stasjon) > td.avgang { grid-column: 6; }
  .routeTable tbody tr:has(> td.stasjon) > td.ankomst:not(.fd-tom) + td.avgang:not(.fd-tom) { margin-left: 10px !important; }
  .routeTable td.ankomst::before, .routeTable td.avgang::before { font-size: 12px; font-weight: 400; opacity: .7; margin-right: 3px; }
  .routeTable td.ankomst::before { content: 'ank'; }
  .routeTable td.avgang::before { content: 'avg'; }
  /* linje 2 og videre */
  .routeTable tbody tr:has(> td.stasjon) > td.km { grid-row: 2; grid-column: 1 / span 2; font-size: 13px !important; opacity: .65; }
  .routeTable td.km::before { content: 'km '; }
  .routeTable tbody tr:has(> td.stasjon) > td:nth-child(n+8) { grid-column: 1 / -1; font-size: 14px !important; white-space: normal !important; }
  .routeTable tr > td:nth-child(8)::before { content: 'Opphold '; opacity: .7; }
  .routeTable tr > td:nth-child(9)::before { content: 'Krysser '; opacity: .7; }
  .routeTable tr > td:nth-child(10)::before { content: 'Forbikjøring '; opacity: .7; }
  .routeTable td.betjening::before { content: 'Betjening '; opacity: .7; }
  .routeTable td.merknad { font-style: italic; }

  /* seksjoner: «Togslag: Gt», «Toglengde: 360m» */
  .routeTable tr.togendring { padding: 8px 12px 4px !important; background: rgba(127,127,127,.10) !important; }
  .routeTable tr.togendring > td { display: inline !important; padding: 0 !important; font-size: 13px !important; text-transform: uppercase; letter-spacing: .04em; opacity: .8; }
  .routeTable tr.togendring strong { font-weight: 700; }


  /* ---------- «Hent rute»: ett kort per tog ----------
     Merk: display uten !important på innpakningene, så FIDO fortsatt kan skjule ting (f.eks. «Legg til»). */
  .distribusjon h4.collapse { font-size: 16px !important; margin: 6px 10px 4px !important; padding: 4px 0 !important; line-height: 1.3 !important; }
  /* Tomme søkeblokker skjules – men aldri en blokk med overskrift eller lenke, som
     «Hent kunngjøringer om infrastruktur relevant for skifting» (Tor bruker den før skifting). */
  .block.noMargin.rutesoek:not(:has(input)):not(:has(h1, h2, h3, h4, h5, a, button, .collapse, .toggler)) { display: none !important; }
  .margin-20:has(> .rutesoek) { margin: 4px 8px !important; }
  .rutesoek.block:has(#tognr, input[type=number]) { padding: 8px 10px !important; margin: 0 0 8px !important; border-radius: 10px !important; background: rgba(127,127,127,.12) !important; border: 1px solid rgba(127,127,127,.3) !important; }
  .rutesoek.block.erValgt:has(#tognr, input[type=number]) { border-color: rgba(90,160,255,.85) !important; }
  .rutesoek.block > .noMargin { display: flex; flex-direction: column; gap: 6px; margin: 0 !important; }
  .rutesoek.block > .noMargin > .block.noMargin:first-child { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; margin: 0 !important; }
  .rutesoek.block > .noMargin > .block.noMargin:first-child > div,
  .rutesoek.block > .noMargin > .block.noMargin:first-child .block.float,
  .rutesoek.block > .noMargin > .block.noMargin:first-child .block.float > div { display: contents; }
  .rutesoek .block.float { float: none !important; }
  .rutesoek [class*="margin"], .rutesoek .noMargin { margin: 0 !important; }
  .rutesoek.block input[type=number] { width: 86px !important; height: 40px !important; font-size: 19px !important; font-weight: 700 !important; padding: 0 8px !important; border-radius: 8px !important; box-sizing: border-box !important; }
  .rutesoek.block input.datepicker { width: 118px !important; height: 38px !important; font-size: 16px !important; padding: 0 8px !important; border-radius: 8px !important; box-sizing: border-box !important; text-align: center; }
  .rutesoek.block .ui-datepicker-trigger { width: 26px !important; height: auto !important; margin-left: -4px !important; cursor: pointer; }
  .rutesoek.block input[type=button] { height: 38px !important; padding: 0 12px !important; font-size: 15px !important; border-radius: 8px !important; margin: 0 !important; width: auto !important; }
  .rutesoek.block input.visOrdre { font-weight: 700 !important; background: #2f6fd6 !important; color: #fff !important; border-color: #2f6fd6 !important; }
  .rutesoek.block input.slettOrdre { opacity: .8; }
  /* togbeskrivelsen: tydelig, ikke kursiv */
  .rutesoek.block > .noMargin > .block.noMargin:nth-child(2) { margin: 0 !important; }
  .rutesoek.block i { display: block; font-style: normal !important; font-weight: 600 !important; font-size: 15px !important; line-height: 1.3 !important; }
  /* «Legg til» og nederste «Slett» på samme linje */
  .rutesoek.block > .noMargin > .block:nth-child(n+3) { display: inline-block; float: none !important; margin: 0 6px 0 0 !important; }
  .rutesoek.block > .noMargin:has(> .block:nth-child(3)) { flex-direction: row; flex-wrap: wrap; align-items: center; }
  .rutesoek.block > .noMargin > .block.noMargin:first-child, .rutesoek.block > .noMargin > .block.noMargin:nth-child(2) { flex: 1 1 100%; }

  /* ---------- kunngjøringer: bare det som betyr noe ----------
     Tilleggsinformasjon stort, så strekning/stasjon, spor og km som små merker, så kvittering.
     Type, tittel, gyldighet og TRASÉ skjules. */
  .bekjentgjoring { display: flex !important; flex-wrap: wrap !important; align-items: center !important; gap: 6px 6px !important;
    padding: 8px 10px !important; margin: 2px 0 8px !important; border-radius: 10px !important; background: rgba(127,127,127,.12) !important; white-space: normal !important; }
  .bekjentgjoring.fd-ukvittert { background: rgba(220,60,60,.16) !important; box-shadow: inset 0 0 0 1px rgba(230,80,80,.7) !important; }
  .bekjentgjoring > div:first-child { order: 0; flex: 1 1 100% !important; display: flex !important; align-items: center !important; gap: 6px !important; font-size: 12px !important; opacity: .7; margin: 0 !important; padding: 0 !important; }
  .bekjentgjoring > div:first-child img { width: 18px !important; height: auto !important; }
  .bekjentgjoring > div:first-child h3 { display: none !important; }
  .bekjentgjoring.fd-ukvittert > div:first-child { opacity: 1; font-weight: 700; }
  .bekjentgjoring > .block { display: none !important; }
  .bekjentgjoring > .block.fd-k-tillegg { display: block !important; order: 1; flex: 1 1 100% !important; margin: 0 !important; font-size: 17px !important; font-weight: 600 !important; line-height: 1.35 !important; }
  .bekjentgjoring > .block.fd-k-tillegg > .label { display: none !important; }
  .bekjentgjoring > .block.fd-k-tillegg .column-300 { width: auto !important; max-width: none !important; white-space: pre-line; }
  .bekjentgjoring > .block.fd-k-sted, .bekjentgjoring > .block.fd-k-spor, .bekjentgjoring > .block.fd-k-km {
    display: inline-flex !important; flex: 0 0 auto !important; width: auto !important; max-width: 100% !important; align-items: baseline !important; gap: 4px !important; order: 2; margin: 0 !important;
    padding: 2px 8px !important; border-radius: 6px !important; border: 1px solid rgba(127,127,127,.45) !important; font-size: 14px !important; font-weight: 600 !important; line-height: 1.3 !important; }
  .bekjentgjoring > .block.fd-k-sted > .label, .bekjentgjoring > .block.fd-k-spor > .label, .bekjentgjoring > .block.fd-k-km > .label { font-size: 11px !important; font-weight: 400 !important; opacity: .7; width: auto !important; }
  .bekjentgjoring .traseLenke, .bekjentgjoring .traseLenke + * { display: none !important; }
  .bekjentgjoring > .block.fd-tom { display: none !important; }
  .bekjentgjoring > .block > div:not(.label) { width: auto !important; max-width: none !important; }
  .bekjentgjoring > .block.kvittering { display: flex !important; order: 3; flex: 1 1 100% !important; flex-wrap: wrap !important; align-items: center !important; gap: 4px 10px !important; margin: 2px 0 0 !important; }
  .bekjentgjoring .kvittering label { display: flex !important; align-items: center !important; gap: 10px !important; min-height: 44px !important; font-size: 15px !important; font-weight: 600 !important; }
  .bekjentgjoring .kvittering input[type=checkbox] { width: 28px !important; height: 28px !important; flex-shrink: 0; }
  /* ID med hake og «lest og forstått»-tekst vises ikke. Avkrysningsboksen vises fortsatt når FIDO viser den. */
  /* Tittelen (hva kunngjøringen gjelder) vises alltid, stort. ID/hake skjules. */
  .bekjentgjoring > div:first-child { display: flex !important; order: 0; opacity: 1 !important; font-size: 0 !important; }
  .bekjentgjoring > div:first-child > :not(h3):not(img) { display: none !important; }
  .bekjentgjoring > div:first-child h3 { display: block !important; margin: 0 !important; font-size: 17px !important; font-weight: 700 !important; line-height: 1.3 !important; opacity: 1 !important; }
  .bekjentgjoring > div:first-child img { width: 22px !important; }
  /* Uten tilleggsinformasjon: vis de andre feltene (type, gyldighet o.l.) som små linjer, så det er klart hva den gjelder */
  .bekjentgjoring.fd-uten-tillegg > .block:not(.fd-tom):not(.kvittering):not(.fd-k-sted):not(.fd-k-spor):not(.fd-k-km) {
    display: flex !important; order: 1; flex: 1 1 100% !important; gap: 6px !important; align-items: baseline !important; margin: 0 !important; font-size: 15px !important; font-weight: 600 !important; line-height: 1.35 !important; }
  .bekjentgjoring.fd-uten-tillegg > .block > .label { font-size: 12px !important; font-weight: 400 !important; opacity: .7; width: auto !important; flex-shrink: 0; }
  .bekjentgjoring .kvittering .kvittert { display: none !important; }
  .bekjentgjoring > .block.kvittering:not(:has(input:not([type=hidden]))) { display: none !important; }
  /* kunngjøringsrader i ruten: rykket inn under stasjonen */
  /* FIDO gir detaljcellen høyde 0 – uten dette legger åpne kunngjøringer seg oppå stasjonene under */
  .routeTable tbody tr:not(.togendring):not(:has(> td.stasjon)) > td { display: block !important; width: auto !important; height: auto !important; max-height: none !important; padding: 0 12px 0 22px !important; }
  `;

  function applyStyle() {
    if (off() || document.getElementById('fido-drakt-css')) return;
    const s = document.createElement('style');
    s.id = 'fido-drakt-css';
    s.textContent = CSS;
    (document.head || document.documentElement).appendChild(s);
  }

  // Tallfelt i vognopptaket: gi talltastatur. Endrer ikke verdier.
  // Vognopptaket er skjult til du trykker på vognopptak-knappen første gang. Det første
  // trykket viser det (uten at FIDO selv merker noe); etter det styrer FIDO knappen som før.
  document.addEventListener('click', (e) => {
    const b = e.target.closest && e.target.closest('input.visVognopptak, button.visVognopptak');
    if (!b || document.documentElement.classList.contains('fd-vo')) return;
    e.preventDefault(); e.stopImmediatePropagation();
    document.documentElement.classList.add('fd-vo');
  }, true);

  function tuneInputs() {
    if (off()) return;
    document.querySelectorAll('#rutesegment-table td').forEach((td) => {
      const label = (td.getAttribute('data-label') || '').toLowerCase();
      if (!/lengde|vekt/.test(label)) return;
      td.querySelectorAll('input').forEach((i) => { if (i.getAttribute('inputmode') !== 'decimal') i.setAttribute('inputmode', 'decimal'); });
    });
  }

  // Marker tomme celler i ruten, så listen bare viser det som har innhold. Endrer ikke innholdet.
  function markEmpty() {
    if (off()) return;
    document.querySelectorAll('.routeTable tbody tr').forEach((tr) => {
      const isStop = !!tr.querySelector(':scope > td.stasjon');
      if (!isStop) { tr.classList.toggle('fd-tom', tr.classList.contains('togendring') && !tr.textContent.trim()); return; }
      tr.querySelectorAll(':scope > td').forEach((td) => {
        if (td.classList.contains('stasjon')) return;
        // Et ikon teller bare hvis verken det eller noe mellom det og cellen er skjult av FIDO
        const shown = (el) => { for (let e = el; e && e !== td; e = e.parentElement) if (getComputedStyle(e).display === 'none' || getComputedStyle(e).visibility === 'hidden') return false; return true; };
        const visibleImg = [...td.querySelectorAll('img,svg')].some(shown);
        const empty = !td.textContent.trim() && !visibleImg && !td.querySelector('input');
        td.classList.toggle('fd-tom', empty);
      });
    });
  }

  // Gi feltene i kunngjøringene klasser etter ledeteksten, så CSS kan vise bare det viktige. Endrer ikke innhold.
  const KFELT = [[/^tilleggsinfo/i, 'fd-k-tillegg'], [/^(stasjon|strekning)/i, 'fd-k-sted'], [/^spor/i, 'fd-k-spor'], [/km/i, 'fd-k-km']];
  function tagAnnouncements() {
    if (off()) return;
    document.querySelectorAll('.bekjentgjoring').forEach((k) => {
      k.querySelectorAll(':scope > .block').forEach((b) => {
        const lab = b.querySelector(':scope > .label');
        const t = lab ? lab.textContent.trim() : '';
        for (const [re, cls] of KFELT) if (re.test(t)) { b.classList.add(cls); break; }
        const val = [...b.children].filter((c) => !c.classList.contains('label') && !c.classList.contains('traseLenke')).map((c) => c.textContent.trim()).join('');
        b.classList.toggle('fd-tom', !val);
      });
      k.classList.toggle('fd-uten-tillegg', !k.querySelector(':scope > .block.fd-k-tillegg:not(.fd-tom)'));
      const cb = k.querySelector('.kvittering input[type=checkbox]');
      const ukvittert = !!cb && !cb.checked && cb.offsetParent !== null;
      k.classList.toggle('fd-ukvittert', ukvittert);
    });
  }

  function addToggle() {
    if (!document.body || document.getElementById('fido-drakt-bryter')) return;
    const b = document.createElement('button');
    b.id = 'fido-drakt-bryter';
    b.type = 'button';
    b.textContent = off() ? 'Drakt på' : 'Drakt av';
    b.setAttribute('aria-label', off() ? 'Slå på mobilvisning' : 'Slå av mobilvisning');
    b.addEventListener('click', () => {
      if (off()) sessionStorage.removeItem(KEY); else sessionStorage.setItem(KEY, '1');
      location.reload();
    });
    // Knappen trenger egen stil også når drakten er av
    b.style.cssText = 'position:fixed;right:10px;bottom:calc(10px + env(safe-area-inset-bottom));z-index:2147483000;height:30px;padding:0 10px;border-radius:15px;opacity:.8;border:1px solid rgba(127,127,127,.5);background:rgba(20,30,40,.85);color:#fff;font:600 12px -apple-system,system-ui,sans-serif';
    document.body.appendChild(b);
  }

  // Togfeltet i «Hent rute»: fyll inn toget du kjører nå (appen setter window.__jobbTog),
  // med riktig dag, så det ikke står igjen et gammelt nummer. Rører ikke feltet hvis du selv har
  // skrevet i det, eller står i det.
  let togSatt = '';
  window.__jobbFyllTog = () => {
    const w = window.__jobbTog;
    const inp = document.querySelector('#tognr') || document.querySelector('.rutesoek.block input[type=number]');
    if (!w || !w.tog || !inp || inp.dataset.jobbEgen === '1' || document.activeElement === inp) return;
    const key = w.tog + '|' + w.dato;
    if (inp.value === String(w.tog) && togSatt === key) return;
    const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    set.call(inp, String(w.tog));
    inp.dispatchEvent(new Event('input', { bubbles: true }));
    inp.dispatchEvent(new Event('change', { bubbles: true }));
    // Dagen: trykk «I dag» eller «I morgen» (de setter bare datoen)
    const today = new Date(); const iso = (d) => d.toLocaleDateString('sv-SE', { timeZone: 'Europe/Oslo' });
    const tomorrow = new Date(today.getTime() + 864e5);
    const box = inp.closest('.rutesoek') || document;
    const btn = [...box.querySelectorAll('input[type=button], button')].find((b) => {
      const t = (b.value || b.textContent || '').trim().toLowerCase();
      return (w.dato === iso(today) && t === 'i dag') || (w.dato === iso(tomorrow) && t === 'i morgen');
    });
    if (btn) btn.click();
    togSatt = key;
  };
  document.addEventListener('input', (e) => { if (e.isTrusted && e.target && (e.target.id === 'tognr' || e.target.type === 'number')) e.target.dataset.jobbEgen = '1'; }, true);

  applyStyle();
  const init = () => {
    applyStyle();
    addToggle();
    tuneInputs();
    markEmpty();
    tagAnnouncements();
    // FIDO bygger om siden selv (Rediger, Ny rad, nytt tog): følg med og sett talltastatur på nye felt
    let queued = false;
    new MutationObserver(() => { if (queued) return; queued = true; requestAnimationFrame(() => { queued = false; tuneInputs(); markEmpty(); tagAnnouncements(); window.__jobbFyllTog(); }); }).observe(document.body, { childList: true, subtree: true });
  };
  document.addEventListener('change', () => setTimeout(tagAnnouncements, 50), true);
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
