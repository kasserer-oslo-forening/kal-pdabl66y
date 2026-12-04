#!/bin/bash
# Holder nøkkelringene på MacBooken i orden rundt bygg som signeres lokalt (Gjøreliste iOS).
#
# Bygget lager en midlertidig nøkkelring «bygg-<run-id>» og setter den som standard. Blir bygget
# avbrutt hardt (Macen sover, runneren startes på nytt), kjører ikke oppryddingen, og Macen spør
# etter passordet til en nøkkelring ingen kjenner (skjedde 3.12.2026). Derfor:
#
#   rydd [behold]   Fjern alle midlertidige bygg-nøkkelringer (unntatt «behold») fra søkelisten og
#                   som standard, og slett dem. Pålogging blir standard igjen. Kjøres før og etter bygget.
#   fjern <kc>      Som over, men bare for én bestemt nøkkelring.
#   rydd-login      Slett tilbakekalte/utløpte utviklersertifikater fra pålogging (aldri Distribution).
#   vakt <kc> <sek> Kjører i bakgrunnen etter at jobben er ferdig; rydder <kc> hvis den fortsatt
#                   henger igjen etter <sek> sekunder (målt på klokka, så søvn teller med).
# Ikke «set -u»: Macens bash 3.2 regner tomme lister som ukjente variabler.
LOGIN="$HOME/Library/Keychains/login.keychain-db"

er_bygg() { case "$(basename "$1")" in bygg.keychain-db|bygg-*.keychain-db) return 0;; esac; return 1; }
uten_anf() { sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//'; }

# $1 = «alle» eller «en», $2 = nøkkelringen som skal beholdes (alle) eller fjernes (en)
rydd() {
  modus="$1"; kc="${2:-}"
  treff() { er_bygg "$1" || return 1; if [ "$modus" = alle ]; then [ "$1" != "$kc" ]; else [ "$1" = "$kc" ]; fi; }

  beholdt=(); fjernet=()
  while IFS= read -r k; do
    k=$(printf '%s' "$k" | uten_anf); [ -n "$k" ] || continue
    if treff "$k"; then fjernet+=("$k"); else beholdt+=("$k"); fi
  done < <(security list-keychains -d user)

  standard=$(security default-keychain -d user | uten_anf)
  if [ ${#fjernet[@]} -gt 0 ]; then
    [ ${#beholdt[@]} -gt 0 ] || beholdt=("$LOGIN")
    security list-keychains -d user -s "${beholdt[@]}"
  fi
  if treff "$standard"; then
    security default-keychain -d user -s "$LOGIN"
    fjernet+=("$standard")
  fi
  [ "$modus" = en ] && fjernet+=("$kc")
  for k in "${fjernet[@]}"; do
    [ -f "$k" ] && security delete-keychain "$k" 2>/dev/null
  done
  [ ${#fjernet[@]} -gt 0 ] && echo "Ryddet bort midlertidig nøkkelring: ${fjernet[*]}"
  return 0
}

# Slett døde utviklersertifikater (tilbakekalt eller utløpt) fra pålogging, så pålogging kan stå i søkelisten
# under bygget uten at Xcode snubler i dem (4.12.2026). Døde sertifikater kan aldri brukes igjen. Aldri Distribution.
rydd_login() {
  n=0
  while read -r hash; do
    if security delete-identity -Z "$hash" "$LOGIN" >/dev/null 2>&1; then n=$((n+1)); echo "Slettet dødt utviklersertifikat ${hash:0:8}… fra pålogging"; fi
  done < <(security find-identity -p codesigning "$LOGIN" 2>/dev/null \
    | grep -E '"(Apple Development|iPhone Developer|Mac Developer|Development):' \
    | grep -E 'CSSMERR_TP_CERT_(REVOKED|EXPIRED)' \
    | grep -oE '[0-9A-F]{40}' | sort -u)
  echo "Pålogging: $n døde utviklersertifikater slettet."
  return 0
}

henger_igjen() {
  [ -f "$1" ] && return 0
  security list-keychains -d user | uten_anf | grep -qxF "$1" && return 0
  [ "$(security default-keychain -d user | uten_anf)" = "$1" ]
}

case "${1:-}" in
  rydd) rydd alle "${2:-}" ;;
  rydd-login) rydd_login ;;
  fjern) rydd en "$2" ;;
  vakt)
    kc="$2"; frist=$(( $(date +%s) + $3 ))
    while [ "$(date +%s)" -lt "$frist" ]; do
      henger_igjen "$kc" || exit 0
      sleep 60
    done
    rydd en "$kc"
    rm -f "$0"
    ;;
  *) sed -n '2,12p' "$0"; exit 1 ;;
esac
