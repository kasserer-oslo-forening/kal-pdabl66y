# Budsjett for Mac

Mac-utgaven av Budsjett (Tor 2.12.2026). Den deler data- og logikkoden med iPhone-appen
(`budsjett-ios/Budsjett/API.swift`, `Models.swift`, `Store.swift`, `Ko.swift`, `Mellomlager.swift` og `Krasjrapport.swift`),
så alt synkes gjennom samme Supabase-funksjon (`budsjett`). Skjermene er egne Mac-skjermer i `BudsjettMac/`.

- **Sidepanel:** Budsjett, Til gjennomgang (med antall), Alle transaksjoner, Plan og alle kontoene med saldo.
- **Budsjettet som regneark:** grupper som kan felles sammen, skriv rett i Fordelt-kolonnen (↩ lagrer, «+500» legger til).
  Høyreklikk en kategori for hurtigvalg (fyll målet, snitt siste 12 mnd, dekk overforbruk, nullstill).
- **Inspektør** for valgt kategori: tall, hurtigvalg, flytt penger, mål og månedens transaksjoner.
- **Transaksjoner** i tabell med sortering og søk: bytt kategori rett i cellen, høyreklikk for flere, dobbeltklikk for å redigere
  (også dele opp på flere kategorier og overføringer). Avstemming mot banken per konto.
- **Til gjennomgang:** forslagene gruppert som på iPhone, «Godta alle», andre forslag, egen kategori, overføring, «Husk valget».
- **Plan:** grafer over tid (inntekt, utgifter, nettoformue) med linjer/søyler, snitt og 12-måneders trend, snitt per kategori, gjeld og langtidsmål.
- **Innstillinger (⌘,):** bankkoblinger (koble til, forny med BankID, fjern), kontoer, kategorier, regler og utlogging.
- Uten nett vises det som sist ble hentet, og endringer legges i kø (samme kode som iPhone).

Hurtigtaster: ⌘N ny transaksjon, ⌥⌘← / ⌥⌘→ forrige/neste måned, ⌘T denne måneden, ⌘R oppdater, ⇧⌘R hent fra banken,
⌘↩ godkjenn valgte, ⌫ slett valgte, ⌘1–4 Budsjett / Til gjennomgang / Alle transaksjoner / Plan.

Bundle-ID er den samme som iPhone-appen (`no.sparhell.budsjett`), så Mac-utgaven er samme app i App Store Connect.
Bygges av `.github/workflows/budsjett-mac.yml`.
