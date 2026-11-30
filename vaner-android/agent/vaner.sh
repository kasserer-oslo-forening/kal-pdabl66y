#!/usr/bin/env bash
# Hjelper for byggejobben (.github/workflows/vaner-claude.yml). Snakker med Edge-funksjonen vaner-agent.
# Bruk: vaner.sh <handling> ['<json med flere felt>']
#   vaner.sh ventende
#   vaner.sh bilde '{"id":"<uuid>"}'
#   vaner.sh svar '{"user_id":"<uuid>","tekst":"…","ids":["<uuid>"]}'
#   vaner.sh behandlet '{"user_id":"<uuid>","ids":["<uuid>"]}'
#   vaner.sh ctx '{"linje":"30.11.2026: …"}'
#   vaner.sh godkjenning '{"kort":"…","tittel":"…","hva":"…"}'
#   vaner.sh data_hent '{"user_id":"<uuid>"}'   /  vaner.sh data_lagre '{"user_id":"<uuid>","data":{…}}'
#   vaner.sh beskrivelse '{"tekst":"…"}'
set -euo pipefail
H="${1:?handling mangler}"; EKSTRA="${2:-{\}}"
: "${VANER_AGENT_NOKKEL:?VANER_AGENT_NOKKEL mangler}"
BODY=$(jq -c --arg h "$H" '. + {handling: $h}' <<<"$EKSTRA")
curl -sS -X POST "https://oqdjxiokzjepznvhbvkn.supabase.co/functions/v1/vaner-agent" \
  -H "content-type: application/json" -H "x-vaner-nokkel: $VANER_AGENT_NOKKEL" --data-binary "$BODY"
echo
