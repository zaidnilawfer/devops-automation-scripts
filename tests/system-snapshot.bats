#!/usr/bin/env bats

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/monitoring/system-snapshot.sh"

setup() {
  export PROC_ROOT="${BATS_TEST_DIRNAME}/fixtures/proc"
  STUB_DIR="$(mktemp -d)"
  # ps prints processes already sorted by memory, as --sort=-pmem would.
  cat > "${STUB_DIR}/ps" <<'STUB'
#!/usr/bin/env bash
cat <<'OUT'
 1201 mysql     12.5 40.2 mysqld
  842 app        3.1 22.7 java
   97 root       0.0  1.4 "quoted"name
OUT
STUB
  chmod +x "${STUB_DIR}/ps"
  PATH="${STUB_DIR}:${PATH}"
}

teardown() {
  rm -rf "$STUB_DIR"
}

# jq_field <json> <filter>
jq_field() {
  jq -r "$2" <<<"$1"
}

# jq_true <json> <expression>: passes when the jq expression is true.
# Numeric comparisons avoid depending on how jq prints 0.40 vs 0.4.
jq_true() {
  jq -e "$2" <<<"$1" >/dev/null
}

@test "outputs valid JSON" {
  run "$SCRIPT" -i 0
  [ "$status" -eq 0 ]
  jq empty <<<"$output"
}

@test "reads load average, uptime and core count from /proc" {
  run "$SCRIPT" -i 0
  jq_true "$output" '.load["1m"] == 0.52 and .load["15m"] == 0.4'
  [ "$(jq_field "$output" '.uptime_seconds')" = "86400" ]
  [ "$(jq_field "$output" '.cpu.cores')" = "4" ]
}

@test "memory uses MemAvailable, not MemFree" {
  run "$SCRIPT" -i 0
  [ "$(jq_field "$output" '.memory.total_bytes')" = "8192000000" ]
  [ "$(jq_field "$output" '.memory.used_bytes')" = "6144000000" ]
  jq_true "$output" '.memory.used_percent == 75'
}

@test "reports swap usage" {
  run "$SCRIPT" -i 0
  jq_true "$output" '.swap.used_percent == 25'
}

@test "-i 0 skips CPU sampling and reports null" {
  run "$SCRIPT" -i 0
  [ "$(jq_field "$output" '.cpu.usage_percent')" = "null" ]
}

@test "includes top processes and escapes quotes in commands" {
  run "$SCRIPT" -i 0 -n 3
  [ "$(jq_field "$output" '.top_processes | length')" = "3" ]
  [ "$(jq_field "$output" '.top_processes[0].command')" = "mysqld" ]
  jq_true "$output" '.top_processes[0].mem_percent == 40.2'
  [ "$(jq_field "$output" '.top_processes[2].command')" = '"quoted"name' ]
}

@test "-n limits the number of processes" {
  run "$SCRIPT" -i 0 -n 1
  [ "$(jq_field "$output" '.top_processes | length')" = "1" ]
}

@test "-n 0 returns an empty process list" {
  run "$SCRIPT" -i 0 -n 0
  [ "$(jq_field "$output" '.top_processes')" = "[]" ]
}

@test "rejects a non-numeric interval" {
  run "$SCRIPT" -i fast
  [ "$status" -eq 2 ]
}
