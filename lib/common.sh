#!/usr/bin/env bash
# Shared helpers for all scripts in this repository.
# Source it with:  source "$(dirname "${BASH_SOURCE[0]}")/../../lib/common.sh"

# Colours are disabled when output is not a terminal (e.g. cron, CI).
if [[ -t 1 ]]; then
  readonly C_RED=$'\e[31m' C_YELLOW=$'\e[33m' C_GREEN=$'\e[32m' C_RESET=$'\e[0m'
else
  readonly C_RED='' C_YELLOW='' C_GREEN='' C_RESET=''
fi

_timestamp() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

log_info()  { printf '%s %s[INFO]%s  %s\n'  "$(_timestamp)" "$C_GREEN"  "$C_RESET" "$*"; }
log_warn()  { printf '%s %s[WARN]%s  %s\n'  "$(_timestamp)" "$C_YELLOW" "$C_RESET" "$*" >&2; }
log_error() { printf '%s %s[ERROR]%s %s\n'  "$(_timestamp)" "$C_RED"    "$C_RESET" "$*" >&2; }

# die <message> [exit_code]
die() {
  log_error "$1"
  exit "${2:-1}"
}

# require_cmd <cmd>... : exit if any required command is missing.
require_cmd() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd" 127
  done
}

# is_integer <value>
is_integer() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

# json_escape <string> : print the string as a JSON string literal (with quotes).
json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '"%s"' "$s"
}
