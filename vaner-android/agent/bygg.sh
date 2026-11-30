#!/usr/bin/env bash
# Starter «Vaner Android → AAB» på main og venter til den er ferdig. Skriver resultatet og jobb-id-en.
# (Push fra GitHub Actions starter ikke andre workflows av seg selv, derfor startes den her.)
set -euo pipefail
R=torsparhell/kal-pdabl66y
: "${GH_TOKEN:?GH_TOKEN mangler}"
FOR=$(date -u +%Y-%m-%dT%H:%M:%SZ)
gh api -X POST "repos/$R/actions/workflows/vaner-android.yml/dispatches" -f ref=main
sleep 15
ID=""
for i in $(seq 1 20); do
  ID=$(gh api "repos/$R/actions/workflows/vaner-android.yml/runs?event=workflow_dispatch&per_page=5" \
    --jq "[.workflow_runs[] | select(.created_at >= \"$FOR\")][0].id // empty")
  [ -n "$ID" ] && break; sleep 10
done
[ -n "$ID" ] || { echo "Fant ikke bygget"; exit 1; }
echo "Bygg: https://github.com/$R/actions/runs/$ID"
while true; do
  S=$(gh api "repos/$R/actions/runs/$ID" --jq '.status + " " + (.conclusion // "")')
  case "$S" in completed*) break;; esac
  sleep 30
done
echo "Resultat: $S"
gh api "repos/$R/actions/runs/$ID/jobs" --jq '.jobs[] | "Jobb \(.id): \(.conclusion)"'
echo "Logg ved feil: gh api repos/$R/actions/jobs/<jobb-id>/logs | tail -200"
[ "$S" = "completed success" ]
