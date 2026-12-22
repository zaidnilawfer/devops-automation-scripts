#!/usr/bin/env bash
# Webhook notifications shared by the monitoring scripts.
#
# Configure with environment variables:
#   NOTIFY_WEBHOOK_URL  Incoming webhook URL. If unset, notifications are skipped.
#   NOTIFY_FORMAT       slack (default) | discord | json
#
# Requires lib/common.sh to be sourced first.

# _notify_payload <severity> <title> <body>
_notify_payload() {
  local severity="$1" title="$2" body="$3" host
  host="$(hostname)"
  local heading="[${severity^^}] ${title} (${host})"

  case "${NOTIFY_FORMAT:-slack}" in
    slack)
      printf '{"text":%s}' "$(json_escape "*${heading}*"$'\n'"${body}")"
      ;;
    discord)
      # Discord rejects content longer than 2000 characters.
      local content="**${heading}**"$'\n'"${body}"
      printf '{"content":%s}' "$(json_escape "${content:0:2000}")"
      ;;
    json)
      printf '{"severity":%s,"title":%s,"host":%s,"message":%s,"timestamp":"%s"}' \
        "$(json_escape "$severity")" "$(json_escape "$title")" "$(json_escape "$host")" \
        "$(json_escape "$body")" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      ;;
    *)
      log_warn "Unknown NOTIFY_FORMAT '${NOTIFY_FORMAT}', expected slack, discord or json"
      return 1
      ;;
  esac
}

# notify_send <severity> <title> <body>
# Posts to NOTIFY_WEBHOOK_URL when it is set. A failed delivery is logged
# but never changes the calling script's exit code: the check result
# matters more than whether the chat message got through.
notify_send() {
  [[ -n "${NOTIFY_WEBHOOK_URL:-}" ]] || return 0
  local payload
  payload="$(_notify_payload "$1" "$2" "$3")" || return 0

  if ! curl --silent --show-error --fail --max-time 10 \
      -X POST -H 'Content-Type: application/json' \
      --data "$payload" "$NOTIFY_WEBHOOK_URL" >/dev/null 2>&1; then
    log_warn "Failed to deliver notification to webhook"
  fi
  return 0
}

# notify_exit_status <exit_code> <title> <line>...
# Maps a script's exit code to a severity (1 = warning, 2+ = critical) and
# sends the problem lines. Does nothing for exit code 0.
notify_exit_status() {
  local code="$1" title="$2"
  shift 2
  (( code == 0 )) && return 0
  local severity=warning
  (( code >= 2 )) && severity=critical
  notify_send "$severity" "$title" "$(printf '%s\n' "$@")"
}
