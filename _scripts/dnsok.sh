#!/usr/bin/env bash
# dnsok - natural-language search in data.norge.no (Felles datakatalog) via its LLM endpoint
#
#   dnsok "Hvordan presterer norske skoler?"      readable list with links
#   dnsok --json "luftkvalitet sanntid" | jq ...  raw {"hits":[...]} for piping
#
# Finds datasets/APIs/services; it does not fetch the data itself. No auth.
set -euo pipefail

json=0
[[ ${1:-} == --json ]] && { json=1; shift; }
[[ -n ${*:-} ]] || { echo 'usage: dnsok [--json] "<spørsmål>"' >&2; exit 2; }

resp=$(jq -nc --arg q "$*" '{query: $q}' |
    curl -fsS --max-time 60 https://data.norge.no/api/search/llm \
        -H 'content-type: application/json' --data-binary @-)

if ((json)); then printf '%s\n' "$resp"; exit 0; fi

# detail page path is the type pluralised: DATASET -> datasets, DATA_SERVICE -> data-services
jq -r '
  if (.hits | length) == 0 then "ingen treff" else
  .hits[] |
  "\(.type)  \(.title)  [\(if .publisher == "" then "?" else .publisher end)]",
  "  \(.rationale)",
  "  https://data.norge.no/nb/\(.type | ascii_downcase | gsub("_"; "-"))s/\(.id)",
  ""
  end' <<<"$resp"
