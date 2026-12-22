#!/usr/bin/env bash
#
# disk-usage-alert.sh - Warn when any mounted filesystem exceeds a threshold.
#
# Usage:
#   disk-usage-alert.sh [-w warn_percent] [-c crit_percent] [-x exclude_regex]
#
# Exit codes:
#   0  all filesystems below the warning threshold
#   1  at least one filesystem above warning
#   2  at least one filesystem above critical, or invalid usage

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "${SCRIPT_DIR}/../../lib/common.sh"
# shellcheck source=../../lib/notify.sh
source "${SCRIPT_DIR}/../../lib/notify.sh"

WARN=80
CRIT=90
EXCLUDE='^(tmpfs|devtmpfs|overlay|squashfs)$'
PROBLEMS=()

usage() {
  sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

while getopts ":w:c:x:h" opt; do
  case "$opt" in
    w) WARN="$OPTARG" ;;
    c) CRIT="$OPTARG" ;;
    x) EXCLUDE="$OPTARG" ;;
    h) usage ;;
    *) usage ;;
  esac
done

if ! is_integer "$WARN" || ! is_integer "$CRIT"; then
  die "Thresholds must be integers" 2
fi
(( WARN < CRIT )) || die "Warning threshold must be lower than critical" 2

# Reads `df -P -T` style output on stdin so it can be tested with fixtures.
evaluate() {
  local worst=0 fstype size used avail pcent mount
  # shellcheck disable=SC2034  # size/used/avail are parsed but unused
  while read -r _ fstype size used avail pcent mount; do
    [[ "$fstype" =~ $EXCLUDE ]] && continue
    pcent="${pcent%\%}"
    is_integer "$pcent" || continue
    if (( pcent >= CRIT )); then
      log_error "CRITICAL ${mount} is ${pcent}% full"
      PROBLEMS+=("CRITICAL ${mount} is ${pcent}% full")
      worst=2
    elif (( pcent >= WARN )); then
      log_warn "WARNING  ${mount} is ${pcent}% full"
      PROBLEMS+=("WARNING ${mount} is ${pcent}% full")
      (( worst < 1 )) && worst=1
    fi
  done < <(tail -n +2)
  return "$worst"
}

status=0
if [[ -n "${DISK_USAGE_INPUT:-}" ]]; then
  evaluate < "$DISK_USAGE_INPUT" || status=$?
else
  evaluate < <(df -P -T) || status=$?
fi

(( status == 0 )) && log_info "All filesystems below ${WARN}%"
notify_exit_status "$status" "Disk usage above threshold" "${PROBLEMS[@]}"
exit "$status"
