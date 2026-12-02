#!/usr/bin/env python3
"""Utviklersertifikat for bygg på MacBooken (runneren torsmbp), 2.12.2026.

Apper som må signeres lokalt (Gjøreliste, app-grupper) får et ferskt utviklersertifikat i en
midlertidig nøkkelring for hvert bygg. Apple tillater bare ett slikt sertifikat «for denne maskinen»,
så sertifikatet trekkes tilbake etter bygget. Da er Macen ren til neste gang.

  mac-signering.py trekk-tilbake <serienummer> ...   – trekker tilbake utviklersertifikater med disse serienumrene
  mac-signering.py trekk-tilbake-nokkelring <fil>    – trekker tilbake utviklersertifikatene som ligger i nøkkelringen

Bare utviklersertifikater røres, aldri distribusjon. Skriptet feiler aldri bygget.
"""
import json, os, re, subprocess, sys, time, urllib.request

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


def norm(s):
    return s.strip().upper().lstrip("0")


def trekk_tilbake(serier):
    serier = {norm(s) for s in serier if s.strip()}
    if not serier:
        print("Ingen serienumre å trekke tilbake.")
        return
    tok = token()
    data = kall("GET", "/certificates?limit=200&fields[certificates]=certificateType,name,serialNumber", tok)["data"]
    for c in data:
        a = c["attributes"]
        if a["certificateType"] in TYPER and norm(a.get("serialNumber", "")) in serier:
            kall("DELETE", f"/certificates/{c['id']}", tok)
            print(f"Trakk tilbake: {a['name']} ({a['serialNumber']})")


def serier_i_nokkelring(fil):
    pem = subprocess.run(["security", "find-certificate", "-a", "-p", fil], capture_output=True, text=True).stdout
    serier = []
    for blokk in re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", pem, re.S):
        ut = subprocess.run(["openssl", "x509", "-noout", "-serial", "-subject"], input=blokk, capture_output=True, text=True).stdout
        m = re.search(r"serial=([0-9A-Fa-f]+)", ut)
        if m and "Development" in ut:
            serier.append(m.group(1))
    return serier


try:
    if len(sys.argv) >= 2 and sys.argv[1] == "trekk-tilbake":
        trekk_tilbake(sys.argv[2:])
    elif len(sys.argv) == 3 and sys.argv[1] == "trekk-tilbake-nokkelring":
        trekk_tilbake(serier_i_nokkelring(sys.argv[2]))
    else:
        print(__doc__)
except Exception as e:
    print(f"::warning::mac-signering: {e}")
sys.exit(0)
