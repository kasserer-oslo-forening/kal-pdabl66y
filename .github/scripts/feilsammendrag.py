#!/usr/bin/env python3
"""Kort feilsammendrag når et bygg feiler (Tor 3.12.2026).

Leser byggeloggene (xcodebuild eller Gradle) og plukker ut bare feillinjene, så Claude
slipper å lese hele jobbloggen. Feilene blir

  1. annotasjoner (::error) – kan leses uten innlogging, fordi repoet er offentlig:
     https://api.github.com/repos/torsparhell/kal-pdabl66y/check-runs/<job-id>/annotations
  2. et sammendrag på bygget (GITHUB_STEP_SUMMARY) med feilene og de siste linjene av loggen.

Bruk: python3 .github/scripts/feilsammendrag.py <logg> [<logg> ...]
Logger som ikke finnes, hoppes over. Scriptet feiler aldri selv.
"""
import os
import re
import sys

MAKS_FEIL = 25
HALE = 30

# /sti/Fil.swift:12:5: error: melding
SWIFT = re.compile(r"^(/[^:\s][^:]*):(\d+):(\d+): (?:fatal )?error: (.*)$")
# e: file:///sti/Fil.kt:12:5 melding   (Kotlin 2)   eller   e: /sti/Fil.kt: (12, 5): melding
KOTLIN = re.compile(r"^e: (?:file://)?(/[^:]+):(\d+):(\d+):? (.*)$")
KOTLIN_GML = re.compile(r"^e: (?:file://)?(/[^:]+): \((\d+), (\d+)\): (.*)$")
# Andre linjer som forteller hva som gikk galt
ANDRE = re.compile(
    r"(^error: |^xcodebuild: error|\*\* (BUILD|ARCHIVE|EXPORT) FAILED \*\*|^FAILURE: |"
    r"Error Downloading App Information|ITMS-\d+|Execution failed for task|"
    r"No profiles for|requires a provisioning profile|^::error::)"
)


def rens(tekst: str) -> str:
    return tekst.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def rel(sti: str) -> str:
    ws = os.environ.get("GITHUB_WORKSPACE", "")
    if ws and sti.startswith(ws.rstrip("/") + "/"):
        return sti[len(ws.rstrip("/")) + 1:]
    m = re.search(r".*/kal-pdabl66y/(.*)$", sti)
    return m.group(1) if m else sti


def main() -> None:
    logger = [p for p in sys.argv[1:] if os.path.isfile(p) and os.path.getsize(p) > 0]
    funn = []  # (fil, linje, kol, melding) eller (None, None, None, linje)
    sett = set()
    siste_logg = None
    for logg in logger:
        siste_logg = logg
        with open(logg, encoding="utf-8", errors="replace") as f:
            for rad in f:
                rad = rad.rstrip("\n")
                m = SWIFT.match(rad) or KOTLIN.match(rad) or KOTLIN_GML.match(rad)
                if m:
                    fil, lin, kol, msg = rel(m.group(1)), m.group(2), m.group(3), m.group(4).strip()
                    nokkel = (fil, lin, msg)
                elif ANDRE.search(rad):
                    fil = lin = kol = None
                    msg = rad.strip()[:300]
                    nokkel = (None, None, msg)
                else:
                    continue
                if nokkel in sett:
                    continue
                sett.add(nokkel)
                funn.append((fil, lin, kol, msg[:300]))
                if len(funn) >= MAKS_FEIL:
                    break
        if len(funn) >= MAKS_FEIL:
            break

    # Filfeil først – det er nesten alltid dem som må rettes
    funn.sort(key=lambda x: x[0] is None)

    if not funn:
        print("::error::Ingen kompilator- eller opplastingsfeil i loggene. Feilen ligger i et annet steg – "
              "se hvilket steg som feilet (jobs-API-et: steps[].conclusion).")
    for fil, lin, kol, msg in funn:
        if fil:
            print(f"::error file={fil},line={lin},col={kol}::{rens(msg)}")
        else:
            print(f"::error::{rens(msg)}")

    sammendrag = os.environ.get("GITHUB_STEP_SUMMARY")
    if not sammendrag:
        return
    with open(sammendrag, "a", encoding="utf-8") as s:
        s.write("### Byggefeil – kort utdrag\n\n")
        if funn:
            for fil, lin, kol, msg in funn:
                s.write(f"- `{fil}:{lin}` {msg}\n" if fil else f"- {msg}\n")
        else:
            s.write("Ingen feillinjer i bygge-loggene – se steget som feilet.\n")
        if siste_logg:
            with open(siste_logg, encoding="utf-8", errors="replace") as f:
                hale = f.readlines()[-HALE:]
            s.write(f"\n<details><summary>Siste {len(hale)} linjer av {os.path.basename(siste_logg)}</summary>\n\n```\n")
            s.write("".join(hale).replace("```", "'''"))
            s.write("\n```\n</details>\n")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # sammendraget skal aldri gjøre vondt verre
        print(f"feilsammendrag.py feilet selv: {e}")
