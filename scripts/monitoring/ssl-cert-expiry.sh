#!/usr/bin/env bash
#
# ssl-cert-expiry.sh - Report how many days remain before TLS certificates expire.
#
# Usage:
#   ssl-cert-expiry.sh [-w warn_days] [-c crit_days] [-t timeout] HOST[:PORT] [HOST[:PORT]...]
#   ssl-cert-expiry.sh -f hosts.txt
#
# Exit codes:
#   0  every certificate is valid for longer than the warning threshold
#   1  at least one certificate expires within the warning threshold
#   2  at least one certificate is within critical, expired, unreachable,
#      or the arguments are invalid

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "${SCRIPT_DIR}/../../lib/common.sh"
# shellcheck source=../../lib/notify.sh
source "${SCRIPT_DIR}/../../lib/notify.sh"

WARN_DAYS=30
CRIT_DAYS=7
TIMEOUT=10
HOST_FILE=""
HOSTS=()

usage() {
  sed -n '3,15p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

parse_args() {
  while getopts ":w:c:t:f:h" opt; do
    case "$opt" in
      w) WARN_DAYS="$OPTARG" ;;
      c) CRIT_DAYS="$OPTARG" ;;
      t) TIMEOUT="$OPTARG" ;;
      f) HOST_FILE="$OPTARG" ;;
      h) usage ;;
      :) log_error "Option -$OPTARG requires a value"; usage ;;
      \?) log_error "Unknown option: -$OPTARG"; usage ;;
    esac
  done
  shift $((OPTIND - 1))
  HOSTS=("$@")

  for value in "$WARN_DAYS" "$CRIT_DAYS" "$TIMEOUT"; do
    is_integer "$value" || die "Numeric option expected, got: $value" 2
  done
  (( CRIT_DAYS < WARN_DAYS )) || die "Critical days must be lower than warning days" 2

  if [[ -n "$HOST_FILE" ]]; then
    [[ -r "$HOST_FILE" ]] || die "Cannot read host file: $HOST_FILE" 2
    mapfile -t -O "${#HOSTS[@]}" HOSTS < <(grep -Ev '^[[:space:]]*(#|$)' "$HOST_FILE")
  fi

  [[ ${#HOSTS[@]} -gt 0 ]] || usage
}

# fetch_not_after <host> <port> -> prints the certificate notAfter date
fetch_not_after() {
  local host="$1" port="$2" cert
  # SNI (-servername) is required for hosts behind shared load balancers/CDNs.
  cert="$(timeout "$TIMEOUT" openssl s_client -servername "$host" \
    -connect "${host}:${port}" </dev/null 2>/dev/null)" || return 1
  openssl x509 -noout -enddate <<<"$cert" 2>/dev/null | sed 's/^notAfter=//'
}

# days_until <date string> -> whole days from now (negative when in the past)
days_until() {
  local expiry_epoch now_epoch
  expiry_epoch="$(date -u -d "$1" +%s 2>/dev/null)" || return 1
  now_epoch="$(date -u +%s)"
  local diff=$(( expiry_epoch - now_epoch ))
  # Bash division truncates toward zero; floor instead so a certificate that
  # expired 4.9 days ago reports 5 days, not 4.
  if (( diff < 0 )); then
    echo $(( -((-diff + 86399) / 86400) ))
  else
    echo $(( diff / 86400 ))
  fi
}

main() {
  require_cmd openssl timeout date
  parse_args "$@"

  local target host port not_after days worst=0
  local -a problems=()
  for target in "${HOSTS[@]}"; do
    host="${target%%:*}"
    port="443"
    [[ "$target" == *:* ]] && port="${target##*:}"

    if ! not_after="$(fetch_not_after "$host" "$port")" || [[ -z "$not_after" ]]; then
      log_error "ERROR    ${host}:${port} - could not retrieve certificate"
      problems+=("ERROR ${host}:${port} - could not retrieve certificate")
      worst=2
      continue
    fi
    if ! days="$(days_until "$not_after")"; then
      log_error "ERROR    ${host}:${port} - unparseable expiry date: ${not_after}"
      problems+=("ERROR ${host}:${port} - unparseable expiry date")
      worst=2
      continue
    fi

    if (( days < 0 )); then
      log_error "EXPIRED  ${host}:${port} - expired $(( -days )) day(s) ago (${not_after})"
      problems+=("EXPIRED ${host}:${port} - expired $(( -days )) day(s) ago")
      worst=2
    elif (( days <= CRIT_DAYS )); then
      log_error "CRITICAL ${host}:${port} - expires in ${days} day(s) (${not_after})"
      problems+=("CRITICAL ${host}:${port} - expires in ${days} day(s)")
      worst=2
    elif (( days <= WARN_DAYS )); then
      log_warn "WARNING  ${host}:${port} - expires in ${days} day(s) (${not_after})"
      problems+=("WARNING ${host}:${port} - expires in ${days} day(s)")
      (( worst < 1 )) && worst=1
    else
      log_info "OK       ${host}:${port} - ${days} day(s) left"
    fi
  done

  notify_exit_status "$worst" "TLS certificate problems" "${problems[@]}"
  exit "$worst"
}

main "$@"
