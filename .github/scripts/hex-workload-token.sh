#!/usr/bin/env bash
# Exchanges a GitHub Actions OIDC token for a package-scoped Hex bearer token.
# The caller must capture stdout and keep the token within the current step.
set -euo pipefail

api="https://hex.pm/api"
audience="hexpm"
server_audience="$(curl -fsS --max-time 30 "${api}/oidc/audience" | jq -er '.audience | strings')"
if [[ "${server_audience}" != "${audience}" ]]; then
  echo "::error::Hex reported an unexpected Workload Identity audience." >&2
  exit 1
fi

oidc_token="$(curl -fsS --max-time 30 \
  --header "Authorization: Bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN:?GitHub OIDC is unavailable}" \
  "${ACTIONS_ID_TOKEN_REQUEST_URL:?GitHub OIDC is unavailable}&audience=${audience}" \
  | jq -er '.value | strings | select(length > 0)')"

curl -fsS --max-time 30 "${api}/oauth/token" \
  --data-urlencode 'grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer' \
  --data-urlencode "assertion=${oidc_token}" \
  --data-urlencode 'scope=package:hexpm/tama_dex' \
  | jq -er '.access_token | strings | select(test("^[A-Za-z0-9._~+/=-]+$"))'
