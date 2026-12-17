#!/usr/bin/env bash
#
# system-snapshot.sh - Print a JSON snapshot of host resource usage.
#
# Usage:
#   system-snapshot.sh [-i cpu_sample_seconds] [-n top_processes] [-p]
#
#   -i  seconds between the two /proc/stat samples used for CPU usage
#       (default 1; 0 skips CPU sampling and reports null)
#   -n  number of top processes by memory to include (default 5)
#   -p  pretty-print (requires jq)
#
# Output fields: hostname, timestamp, uptime_seconds, load (1/5/15m),
# cpu (cores, usage_percent), memory and swap (bytes, used_percent),
# top_processes (pid, user, cpu_percent, mem_percent, command).
#
# PROC_ROOT can point at a fake /proc tree for testing.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "${SCRIPT_DIR}/../../lib/common.sh"

PROC="${PROC_ROOT:-/proc}"
INTERVAL=1
TOP_N=5
PRETTY=false

usage() {
  sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

while getopts ":i:n:ph" opt; do
  case "$opt" in
    i) INTERVAL="$OPTARG" ;;
    n) TOP_N="$OPTARG" ;;
    p) PRETTY=true ;;
    h) usage ;;
    *) usage ;;
  esac
done
is_integer "$INTERVAL" || die "-i must be a whole number of seconds" 2
is_integer "$TOP_N" || die "-n must be a whole number" 2

# Escape a string for safe inclusion in JSON.
json_str() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\n'/ }"
  printf '"%s"' "$s"
}

# meminfo_kb <Field> -> value in kB from /proc/meminfo (0 if missing)
meminfo_kb() {
  awk -v key="$1:" '$1 == key { print $2; found = 1 } END { if (!found) print 0 }' "${PROC}/meminfo"
}

# percent <part> <whole> -> one-decimal percentage, or 0 when whole is 0
percent() {
  awk -v p="$1" -v w="$2" 'BEGIN { if (w > 0) printf "%.1f", p * 100 / w; else print 0 }'
}

# cpu_totals -> "idle total" jiffies from the aggregate cpu line
cpu_totals() {
  awk '$1 == "cpu" {
         idle = $5 + $6           # idle + iowait
         total = 0
         for (i = 2; i <= NF; i++) total += $i
         print idle, total
         exit
       }' "${PROC}/stat"
}

cpu_usage() {
  (( INTERVAL == 0 )) && { echo null; return; }
  local idle1 total1 idle2 total2
  read -r idle1 total1 < <(cpu_totals)
  sleep "$INTERVAL"
  read -r idle2 total2 < <(cpu_totals)
  local d_total=$(( total2 - total1 )) d_idle=$(( idle2 - idle1 ))
  percent $(( d_total - d_idle )) "$d_total"
}

top_processes() {
  (( TOP_N == 0 )) && { printf '[]'; return; }
  local first=true pid user cpu mem cmd
  printf '['
  while read -r pid user cpu mem cmd; do
    $first || printf ','
    first=false
    printf '{"pid":%s,"user":%s,"cpu_percent":%s,"mem_percent":%s,"command":%s}' \
      "$pid" "$(json_str "$user")" "$cpu" "$mem" "$(json_str "$cmd")"
  done < <(ps -eo pid=,user=,pcpu=,pmem=,comm= --sort=-pmem | head -n "$TOP_N")
  printf ']'
}

main() {
  require_cmd awk ps
  local load1 load5 load15 uptime cores
  read -r load1 load5 load15 _ < "${PROC}/loadavg"
  read -r uptime _ < "${PROC}/uptime"
  cores="$(grep -c '^processor' "${PROC}/cpuinfo" || true)"

  local mem_total mem_avail swap_total swap_free
  mem_total=$(( $(meminfo_kb MemTotal) * 1024 ))
  mem_avail=$(( $(meminfo_kb MemAvailable) * 1024 ))
  swap_total=$(( $(meminfo_kb SwapTotal) * 1024 ))
  swap_free=$(( $(meminfo_kb SwapFree) * 1024 ))
  local mem_used=$(( mem_total - mem_avail )) swap_used=$(( swap_total - swap_free ))

  local json
  json="$(printf '{"hostname":%s,"timestamp":"%s","uptime_seconds":%s,' \
            "$(json_str "$(hostname)")" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${uptime%.*}")"
  json+="$(printf '"load":{"1m":%s,"5m":%s,"15m":%s},' "$load1" "$load5" "$load15")"
  json+="$(printf '"cpu":{"cores":%s,"usage_percent":%s},' "${cores:-0}" "$(cpu_usage)")"
  json+="$(printf '"memory":{"total_bytes":%s,"available_bytes":%s,"used_bytes":%s,"used_percent":%s},' \
            "$mem_total" "$mem_avail" "$mem_used" "$(percent "$mem_used" "$mem_total")")"
  json+="$(printf '"swap":{"total_bytes":%s,"used_bytes":%s,"used_percent":%s},' \
            "$swap_total" "$swap_used" "$(percent "$swap_used" "$swap_total")")"
  json+="$(printf '"top_processes":%s}' "$(top_processes)")"

  if $PRETTY; then
    require_cmd jq
    jq . <<<"$json"
  else
    printf '%s\n' "$json"
  fi
}

main
