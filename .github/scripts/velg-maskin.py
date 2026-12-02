#!/usr/bin/env python3
"""Velger byggemaskin for et Apple-bygg: MacBooken (runnerne torsmbp*) eller GitHub (xcode-27). Tor 2.12.2026.

Regelen: bygg der det blir FERDIG først.
- Er en Mac-runner på og ledig: Macen med en gang.
- Er alle Mac-runnerne opptatt: estimer når en blir ledig (ut fra hvor lenge byggene som kjører
  pleier å ta på Macen) og sammenlign «vent + byggetid på Macen» med «kø + byggetid på GitHub».
  Lønner det seg å vente, venter vi her (på en gratis ubuntu-maskin) og ser på nytt hvert 20. sekund.
  Blir en Mac ledig: Macen. Blir det ikke lenger lønnsomt å vente, eller Macen går av nett: GitHub.
- Køen ligger altså her, ikke hos GitHub: et bygg blir aldri stående og vente på en Mac som har sovnet.
- Byggetidene måles fra de siste vellykkede byggene (GitHub-API-et), per workflow og per maskin.
- Feiler noe (token mangler, API-et svarer ikke): GitHub. Bygget stopper aldri av den grunn.

Skriver runs_on og mac til $GITHUB_OUTPUT og en kort forklaring til $GITHUB_STEP_SUMMARY.
Miljø: GH_TOKEN (RUNNER_TOKEN, Administration: read), REPO, WORKFLOW (filnavnet, f.eks. brev-ios.yml), RUN_ID.
"""
import datetime as dt, json, os, sys, time, urllib.request

MAC_ETIKETTER = '["self-hosted","macOS","ARM64"]'
GITHUB = '"xcode-27"'
STANDARD_MAC = 4.0      # min, når vi ikke har målinger
STANDARD_GITHUB = 12.0  # min, inkl. vanlig kø hos GitHub
GITHUB_KO = 2.0         # min, typisk ventetid på en GitHub-Mac
MAKS_VENT = 25 * 60     # sek, aldri vent lenger enn dette her
SJEKK = 20              # sek mellom hver ny vurdering

REPO = os.environ.get("REPO", "")
WF = os.environ.get("WORKFLOW", "")
RUN_ID = os.environ.get("RUN_ID", "")
TOKEN = os.environ.get("GH_TOKEN", "")
API = "https:" + "//api.github.com/repos/" + REPO


def get(sti, auth=True):
    h = {"Accept": "application/vnd.github+json", "User-Agent": "velg-maskin"}
    if auth and TOKEN:
        h["Authorization"] = "Bearer " + TOKEN
    with urllib.request.urlopen(urllib.request.Request(API + sti, headers=h), timeout=20) as r:
        return json.load(r)


def tid(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00")) if s else None


def er_mac(job):
    return (job.get("runner_name") or "").startswith("torsmbp")


def byggejobb(jobs):
    return [j for j in jobs if j.get("name") != "velg-maskin"]


# --- Målte byggetider (minutter) per workflow og maskin -------------------------------------------
_snitt = {}


def snitt(wf_fil):
    """(mac_min, github_min) for en workflow, ut fra de siste vellykkede byggene."""
    if wf_fil in _snitt:
        return _snitt[wf_fil]
    mac, gh = [], []
    try:
        runs = get(f"/actions/workflows/{wf_fil}/runs?status=success&per_page=8")["workflow_runs"]
        for r in runs:
            for j in byggejobb(get(f"/actions/runs/{r['id']}/jobs")["jobs"]):
                if j.get("started_at") and j.get("completed_at"):
                    m = (tid(j["completed_at"]) - tid(j["started_at"])).total_seconds() / 60
                    (mac if er_mac(j) else gh).append(m)
    except Exception as e:
        print(f"Fikk ikke målt byggetider for {wf_fil}: {e}")
    med = lambda v, std: sorted(v)[len(v) // 2] if v else std
    _snitt[wf_fil] = (med(mac, STANDARD_MAC), med(gh, STANDARD_GITHUB))
    return _snitt[wf_fil]


# --- Hva Macen holder på med nå --------------------------------------------------------------------
def mac_runnere():
    data = get("/actions/runners?per_page=100")["runners"]
    return [r for r in data if r["name"].startswith("torsmbp") and r["status"] == "online"]


def mac_belastning():
    """Liste over Mac-jobber som kjører (med gjenstående minutter) og som står i kø hos GitHub for Macen."""
    kjorer, ko = [], []
    for status in ("in_progress", "queued"):
        for r in get(f"/actions/runs?status={status}&per_page=50")["workflow_runs"]:
            if str(r["id"]) == RUN_ID:
                continue
            wf_fil = (r.get("path") or "").split("/")[-1]
            for j in byggejobb(get(f"/actions/runs/{r['id']}/jobs")["jobs"]):
                mac_min = snitt(wf_fil)[0] if wf_fil else STANDARD_MAC
                if j["status"] == "in_progress" and er_mac(j):
                    gatt = (dt.datetime.now(dt.timezone.utc) - tid(j["started_at"])).total_seconds() / 60
                    kjorer.append(max(0.5, mac_min - gatt))
                elif j["status"] == "queued" and "self-hosted" in (j.get("labels") or []):
                    ko.append(mac_min)
    return kjorer, ko


def mac_ferdig_om(antall_runnere, egen_mac):
    """Estimert tid (min) til dette bygget er ferdig på Macen, hvis det stiller seg i kø nå."""
    kjorer, ko = mac_belastning()
    ledig = sorted(kjorer + [0.0] * max(0, antall_runnere - len(kjorer)))[:antall_runnere] or [0.0]
    for m in ko:                      # byggene som allerede står i kø for Macen går først
        ledig.sort()
        ledig[0] += m
    ledig.sort()
    return ledig[0], ledig[0] + egen_mac, len(kjorer), len(ko)


def skriv(valg, mac, grunn):
    print(grunn)
    with open(os.environ.get("GITHUB_OUTPUT", "/dev/null"), "a") as f:
        f.write(f"runs_on={valg}\nmac={'true' if mac else 'false'}\n")
    with open(os.environ.get("GITHUB_STEP_SUMMARY", "/dev/null"), "a") as f:
        f.write(f"Byggemaskin: {'MacBooken (torsmbp)' if mac else 'GitHub (xcode-27)'} – {grunn}\n")


def main():
    if not TOKEN:
        return skriv(GITHUB, False, "RUNNER_TOKEN mangler, bruker GitHub")
    egen_mac, egen_gh = snitt(WF)
    gh_total = egen_gh + GITHUB_KO
    start = time.time()
    while True:
        runnere = mac_runnere()
        if not runnere:
            return skriv(GITHUB, False, "Macen er av eller uten nett")
        if any(not r["busy"] for r in runnere):
            return skriv(MAC_ETIKETTER, True, f"Mac-runner ledig (Macen ca. {egen_mac:.0f} min, GitHub ca. {gh_total:.0f} min)")
        vent, mac_total, n_kjorer, n_ko = mac_ferdig_om(len(runnere), egen_mac)
        ventet = (time.time() - start) / 60
        print(f"Macen opptatt ({n_kjorer} kjører, {n_ko} i kø): ledig om ca. {vent:.1f} min → ferdig om {mac_total:.1f} min. "
              f"GitHub: ferdig om {gh_total:.1f} min. Ventet {ventet:.1f} min.")
        if mac_total >= gh_total:
            return skriv(GITHUB, False, f"Macen opptatt i ca. {vent:.0f} min til – GitHub blir ferdig først ({gh_total:.0f} min)")
        if time.time() - start > MAKS_VENT:
            return skriv(GITHUB, False, "Ventet for lenge på Macen")
        # Begge tidene regnes fra nå, så tiden vi alt har ventet teller ikke mot noen av dem.
        time.sleep(SJEKK)


try:
    main()
except Exception as e:
    skriv(GITHUB, False, f"Maskinvalget feilet ({type(e).__name__}: {e}), bruker GitHub")
sys.exit(0)
