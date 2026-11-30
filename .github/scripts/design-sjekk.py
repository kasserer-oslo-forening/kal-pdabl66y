#!/usr/bin/env python3
"""Designsjekk for Tors iOS-apper (Tor 30.11.2026).

Kjøres i hver iOS-workflow før bygget. Stopper bygget hvis koden bryter
designreglene i design/IOS-DESIGNREGLER.md.

To slags regler:
  * forbudt: mønsteret skal aldri finnes (bygget stopper ved første treff).
  * sperre:  mønsteret finnes fra før i noen apper. Antallet per app står i
             design/sjekk-grunnlinje.json og kan bare gå NED. Går det opp,
             stopper bygget. Går det ned, skal grunnlinja senkes i samme commit.
  * påkrevd: mønsteret MÅ finnes i appen (for eksempel systemets fanelinje i Jobb).

Bruk:
  python3 .github/scripts/design-sjekk.py jobb-ios          # sjekk én app
  python3 .github/scripts/design-sjekk.py --alle            # sjekk alle
  python3 .github/scripts/design-sjekk.py --senk jobb-ios   # senk grunnlinja etter opprydding

Grunnlinja skal ALDRI økes for å få et bygg gjennom. Bare Tor kan godkjenne det.
"""
import json, pathlib, re, sys

ROT = pathlib.Path(__file__).resolve().parents[2]
GRUNNLINJE = ROT / "design" / "sjekk-grunnlinje.json"
APPER = ["gjoreliste-ios", "motelogg-ios", "almanakk-ios", "brev-ios", "budsjett-ios", "jobb-ios", "hjem-ios"]

# (navn, regex, forklaring)
FORBUDT = [
    ("UIRequiresFullScreen", r"UIRequiresFullScreen\s*=\s*YES|<key>UIRequiresFullScreen</key>\s*<true/>",
     "Appen blir skalert på den indre skjermen til iPhone Duo og kan ikke deles med andre apper."),
    ("FAB", r"\bFloatingActionButton\b|\bFAB\b",
     "Flytende «+»-knapp er Material Design. Legg hovedhandlingen i verktøylinja (havner nederst i søylen på Duo)."),
]
SPERRE = [
    ("UIScreen.main", r"UIScreen\.main\b",
     "Tvetydig på en telefon med to skjermer. Bruk vinduets størrelse eller size classes."),
    ("ToolbarSpacer(.fixed)", r"ToolbarSpacer\(\s*\.fixed",
     "Lag ikke egne mellomrom i verktøylinja. Bruk ToolbarItemGroup, så søylen på Duo pakker riktig."),
    ("tabBarMinimizeBehavior(.never)", r"tabBarMinimizeBehavior\(\s*\.never",
     "La systemet bestemme når fanene krymper (Duo: oppgaveskjermer skal beholde verktøyknappene)."),
    ("font(.system(size:))", r"\.font\(\s*\.system\(\s*size\s*:",
     "Faste skriftstørrelser følger ikke Dynamic Type. Bruk tekststiler (.body, .headline …)."),
    (".monospaced()", r"\.monospaced\(\)",
     "Skrift med lik bredde ser ut som en terminal. Bruk .monospacedDigit() for tall."),
    ("onTapGesture", r"\.onTapGesture\b",
     "Gir ingen trykkmarkering eller VoiceOver-knapp. Bruk Button."),
    ("asyncAfter", r"DispatchQueue\.main\.asyncAfter",
     "Faste pauser kan ikke avbrytes. Bruk animasjoner/overganger fra systemet."),
    ("skjult navigasjonslinje", r"navigationBarHidden\(\s*true|\.toolbar\(\s*\.hidden\s*,\s*for:\s*\.navigationBar",
     "Uten systemets navigasjonslinje får appen ikke søylen på Duo."),
    ("skjult tilbake-knapp", r"navigationBarBackButtonHidden\(\s*true",
     "Tilbake skal alltid virke (sveip fra kanten og knappen øverst i søylen)."),
    ("egen linje øverst/nederst", r"\.safeAreaInset\(\s*edge:\s*\.(top|bottom)",
     "Egne linjer flytter seg ikke til søylen på Duo og spiser av den lave skjermen. Bruk toolbar."),
]
PAAKREVD = {
    "jobb-ios": [("systemets fanelinje", r"\bTabView\b", "Jobb skal bruke TabView, så fanene havner i søylen på Duo og i sidepanelet på den indre skjermen.")],
    "budsjett-ios": [("systemets fanelinje", r"\bTabView\b", "Budsjett skal bruke TabView.")],
}


def filer(app):
    d = ROT / app
    for p in d.rglob("*"):
        if p.suffix in (".swift", ".plist", ".pbxproj") and "Tests" not in p.parts and ".build" not in p.parts:
            yield p


def tell(app):
    tekst = {p: p.read_text(encoding="utf-8", errors="ignore") for p in filer(app)}
    def antall(rx):
        r = re.compile(rx)
        return sum(len(r.findall(t)) for t in tekst.values()), [
            f"{p.relative_to(ROT)}:{t.count(chr(10), 0, m.start()) + 1}" for p, t in tekst.items() for m in r.finditer(t)]
    return antall


def sjekk(app, grunn, senk=False):
    antall = tell(app)
    feil, merknader = [], []
    for navn, rx, hvorfor in FORBUDT:
        n, steder = antall(rx)
        if n:
            feil.append(f"{navn}: forbudt ({hvorfor}) – {', '.join(steder[:5])}")
    g = grunn.setdefault(app, {})
    for navn, rx, hvorfor in SPERRE:
        n, steder = antall(rx)
        tak = g.get(navn, 0)
        if senk:
            g[navn] = n
        elif n > tak:
            feil.append(f"{navn}: {n} steder, grunnlinja tillater {tak}. {hvorfor}\n      Nye steder: {', '.join(steder[-(n - tak):])}")
        elif n < tak:
            merknader.append(f"{navn}: {n} steder (grunnlinje {tak}). Bra! Senk grunnlinja: python3 .github/scripts/design-sjekk.py --senk {app}")
    for navn, rx, hvorfor in PAAKREVD.get(app, []):
        n, _ = antall(rx)
        if n == 0:
            feil.append(f"{navn} mangler. {hvorfor}")
    return feil, merknader


def main(argv):
    senk = "--senk" in argv
    apper = APPER if "--alle" in argv else [a for a in argv if not a.startswith("--")]
    if not apper:
        print(__doc__); return 2
    grunn = json.loads(GRUNNLINJE.read_text()) if GRUNNLINJE.exists() else {}
    status = 0
    for app in apper:
        feil, merknader = sjekk(app, grunn, senk)
        for m in merknader:
            print(f"::notice title=Designsjekk {app}::{m}")
        for f in feil:
            print(f"::error title=Designsjekk {app}::{f}")
        if feil:
            status = 1
            print(f"\n{app}: designsjekken stoppet bygget. Se design/IOS-DESIGNREGLER.md og {app}/DESIGN.md.")
        else:
            print(f"{app}: designsjekk OK")
    if senk:
        GRUNNLINJE.write_text(json.dumps(grunn, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
        print(f"Grunnlinja skrevet: {GRUNNLINJE.relative_to(ROT)}")
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
