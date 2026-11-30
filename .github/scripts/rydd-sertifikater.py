#!/usr/bin/env python3
"""Rydder gamle utviklersertifikater hos Apple før et bygg.

Hvert skybygg lager et nytt utviklersertifikat, og Apple har et tak på hvor mange som kan finnes.
Skriptet trekker bare tilbake utviklersertifikater (aldri distribusjon, som TestFlight bruker),
og bare når det trengs: når det er TERSKEL eller flere. Sertifikater laget de siste
FERSKE_TIMER timene får stå, siden et annet bygg kan bruke dem akkurat nå.
Skriptet feiler aldri bygget: går noe galt, skrives en advarsel og bygget fortsetter.
"""
import datetime as dt, json, os, sys, time, urllib.request

TERSKEL = 3
FERSKE_TIMER = 1  # Tor 1.12.2026: 1 time (var 2)
TYPER = {"DEVELOPMENT", "IOS_DEVELOPMENT", "MAC_APP_DEVELOPMENT"}
API = "https:" + "//api.appstoreconnect.apple.com/v1"

def token():
    import jwt  # PyJWT
    key = open(os.environ["KEY_PATH"]).read()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
                      key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})

def kall(metode, sti, tok):
    req = urllib.request.Request(API + sti, method=metode, headers={"Authorization": "Bearer " + tok})
    with urllib.request.urlopen(req, timeout=30) as r:
        body = r.read()
        return json.loads(body) if body else None

def main():
    tok = token()
    data = kall("GET", "/certificates?limit=200&fields[certificates]=certificateType,name,expirationDate", tok)["data"]
    dev = [c for c in data if c["attributes"]["certificateType"] in TYPER]
    print(f"Utviklersertifikater: {len(dev)} (rydder fra {TERSKEL})")
    if len(dev) < TERSKEL:
        return
    # Sertifikater varer ett år, så laget-tidspunktet er utløpsdato minus ett år.
    grense = dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=365) - dt.timedelta(hours=FERSKE_TIMER)
    for c in dev:
        utl = dt.datetime.fromisoformat(c["attributes"]["expirationDate"].replace("Z", "+00:00"))
        if utl > grense:
            print(f"Lar stå (nytt, kan være i bruk): {c['attributes']['name']}")
            continue
        kall("DELETE", f"/certificates/{c['id']}", tok)
        print(f"Trakk tilbake: {c['attributes']['name']} (utløp {utl.date()})")

try:
    main()
except Exception as e:
    print(f"::warning::Fikk ikke ryddet sertifikater: {e}")
sys.exit(0)
