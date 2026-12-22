#!/usr/bin/env bash
#
# http-health-check.sh - Check one or more HTTP endpoints and report status.
#
# Usage:
#   http-health-check.sh [-t timeout] [-r retries] [-e expected_status] URL [URL...]
#   http-health-check.sh -f urls.txt
#
# Exit codes:
#   0  all endpoints healthy
#   1  one or more endpoints unhealthy
#   2  invalid usage

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "${SCRIPT_DIR}/../../lib/common.sh"
# shellcheck source=../../lib/notify.sh
source "${SCRIPT_DIR}/../../lib/notify.sh"

TIMEOUT=5
RETRIES=2
EXPECTED_STATUS=200
URL_FILE=""

usage() {
  sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

parse_args() {
  while getopts ":t:r:e:f:h" opt; do
    case "$opt" in
      t) TIMEOUT="$OPTARG" ;;
      r) RETRIES="$OPTARG" ;;
      e) EXPECTED_STATUS="$OPTARG" ;;
      f) URL_FILE="$OPTARG" ;;
      h) usage ;;
      :) log_error "Option -$OPTARG requires a value"; usage ;;
      \?) log_error "Unknown option: -$OPTARG"; usage ;;
    esac
  done
  shift $((OPTIND - 1))
  URLS=("$@")

  for value in "$TIMEOUT" "$RETRIES" "$EXPECTED_STATUS"; do
    is_integer "$value" || die "Numeric option expected, got: $value" 2
  done

  if [[ -n "$URL_FILE" ]]; then
    [[ -r "$URL_FILE" ]] || die "Cannot read URL file: $URL_FILE" 2
    # Ignore blank lines and comments.
    mapfile -t -O "${#URLS[@]}" URLS < <(grep -Ev '^[[:space:]]*(#|$)' "$URL_FILE")
  fi

  [[ ${#URLS[@]} -gt 0 ]] || usage
}

# check_url <url> -> prints "<status> <time>" ; returns 0 when healthy
check_url() {
  local url="$1" attempt result status time_total
  for ((attempt = 0; attempt <= RETRIES; attempt++)); do
    result="$(curl --silent --output /dev/null --max-time "$TIMEOUT" \
      --write-out '%{http_code} %{time_total}' "$url" 2>/dev/null || true)"
    status="${result%% *}"
    time_total="${result##* }"
    if [[ "$status" == "$EXPECTED_STATUS" ]]; then
      printf '%s %s\n' "$status" "$time_total"
      return 0
    fi
    (( attempt < RETRIES )) && sleep 1
  done
  printf '%s %s\n' "${status:-000}" "${time_total:-0}"
  return 1
}

main() {
  require_cmd curl
  parse_args "$@"

  local url output failures=0
  local -a problems=()
  for url in "${URLS[@]}"; do
    if output="$(check_url "$url")"; then
      log_info "UP    ${url} (status=${output%% *}, time=${output##* }s)"
    else
      log_warn "DOWN  ${url} (status=${output%% *}, expected=${EXPECTED_STATUS})"
      problems+=("DOWN ${url} (status ${output%% *}, expected ${EXPECTED_STATUS})")
      failures=$((failures + 1))
    fi
  done

  if (( failures > 0 )); then
    log_error "${failures}/${#URLS[@]} endpoint(s) unhealthy"
    notify_exit_status 2 "${failures}/${#URLS[@]} endpoint(s) unhealthy" "${problems[@]}"
    exit 1
  fi
  log_info "All ${#URLS[@]} endpoint(s) healthy"
}

main "$@"
