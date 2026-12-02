#!/usr/bin/env bash
# Prints the Hex state of one tama_dex release as GitHub step outputs:
#
#   package=live|approved|staged|missing
#   docs=live|approved|staged|missing
#   approval_url=<the staged release page, when anything is staged>
#
# A staged release is not served by the public releases endpoint. Read its
# state using a short-lived Workload Identity access token.
#
# - live: the public release endpoint serves it.
# - approved: approved, but not served yet. Don't upload it again.
# - staged: waiting for an owner's approval. Don't upload it again.
# - missing: never uploaded, or its staged upload was rejected or expired.
#
# Any other answer stops with an error rather than risk a second upload.
#
# Usage: hex-release-state.sh VERSION PACKAGE_SHA256
set -euo pipefail

package_name="tama_dex"
version="${1:?usage: hex-release-state.sh VERSION PACKAGE_SHA256}"
checksum="${2:?usage: hex-release-state.sh VERSION PACKAGE_SHA256}"
api="${HEX_API_URL:-https://hex.pm/api}"
release_url="${api}/packages/${package_name}/releases/${version}"
body="$(mktemp)"
trap 'rm -f "${body}"' EXIT

authenticate() {
  if [[ -n "${HEX_ACCESS_TOKEN:-}" ]]; then
    return
  fi
  if [[ "${api}" != https://hex.pm/api ]]; then
    echo "::error::An explicit access token is required for a custom Hex API URL." >&2
    exit 1
  fi
  HEX_ACCESS_TOKEN="$("$(dirname -- "${BASH_SOURCE[0]}")/hex-workload-token.sh")"
  echo "::add-mask::${HEX_ACCESS_TOKEN}" >&2
}

# get URL [AUTH]: writes the response body to $body and prints the status.
get() {
  local args=(--silent --show-error --max-time 30 --output "${body}" --write-out '%{http_code}')
  if [[ -n "${2:-}" ]]; then
    args+=(--header "authorization: Bearer ${2}")
  fi
  curl "${args[@]}" "$1"
}

# staged URL: approved, staged or missing, from a staged-release endpoint.
# It runs in a command substitution, where errexit doesn't apply, so every
# failure exits explicitly.
staged() {
  local status state
  status="$(get "$1" "${HEX_ACCESS_TOKEN}")" || exit 1

  case "${status}" in
    200)
      if ! state="$(jq -er '.status | strings' "${body}")"; then
        echo "::error::Hex answered $1 without a readable status" >&2
        exit 1
      fi

      case "${state}" in
        staged | approved)
          if [[ "$1" == "${release_url}/staged" ]] &&
             ! jq -e --arg checksum "${checksum}" '.checksum == $checksum' "${body}" >/dev/null; then
            echo "::error::The staged Hex package does not match the built archive." >&2
            exit 1
          fi
          echo "${state}"
          ;;
        # Nothing is pending, so it can be uploaded again.
        rejected | expired) echo missing ;;
        *)
          echo "::error::Hex answered $1 with an unknown status" >&2
          exit 1
          ;;
      esac
      ;;
    404) echo missing ;;
    *)
      echo "::error::Hex answered ${status} for $1" >&2
      exit 1
      ;;
  esac
}

status="$(get "${release_url}")"

case "${status}" in
  200)
    package="live"
    if ! jq -e --arg checksum "${checksum}" '.checksum == $checksum' "${body}" >/dev/null; then
      echo "::error::The live Hex package does not match the built archive." >&2
      exit 1
    fi
    if ! jq -e '
      .oidc_claims.repository == "kritama/tama-dex" and
      .oidc_claims.workflow_ref == "kritama/tama-dex/.github/workflows/release.yml@refs/heads/main" and
      .oidc_claims.environment == "release"
    ' "${body}" >/dev/null; then
      echo "::error::The live Hex package does not have this workflow's Workload Identity provenance." >&2
      exit 1
    fi
    if ! has_docs="$(jq -r '.has_docs | if type == "boolean" then . else error("expected has_docs") end' "${body}")"; then
      echo "::error::Hex did not report whether release documentation is live." >&2
      exit 1
    fi

    if [[ "${has_docs}" == "true" ]]; then
      docs="live"
    else
      authenticate
      docs="$(staged "${release_url}/docs/staged")"
    fi
    ;;
  404)
    authenticate
    package="$(staged "${release_url}/staged")"
    docs="$(staged "${release_url}/docs/staged")"
    ;;
  *)
    echo "::error::Hex answered ${status} when asked for ${package_name} ${version}" >&2
    exit 1
    ;;
esac

# staged() runs in a subshell, so the approval page is read here.
approval_url=""

if [[ "${package}" == "staged" || "${docs}" == "staged" ]]; then
  for path in staged docs/staged; do
    status="$(get "${release_url}/${path}" "${HEX_ACCESS_TOKEN}")"
    [[ "${status}" == "200" ]] || continue
    state="$(jq -r '.status' "${body}")"

    if [[ "${state}" == "staged" ]]; then
      approval_url="$(jq -r '.html_url // empty' "${body}")"
      break
    fi
  done
fi

echo "package=${package}"
echo "docs=${docs}"
echo "approval_url=${approval_url:-https://hex.pm/dashboard}"
