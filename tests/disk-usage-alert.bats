#!/usr/bin/env bats

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/monitoring/disk-usage-alert.sh"
FIXTURES="${BATS_TEST_DIRNAME}/fixtures"

@test "exits 0 when all filesystems are below the warning threshold" {
  DISK_USAGE_INPUT="${FIXTURES}/df_ok.txt" run "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "ignores excluded filesystem types such as tmpfs" {
  DISK_USAGE_INPUT="${FIXTURES}/df_ok.txt" run "$SCRIPT"
  [[ "$output" != *"/dev/shm"* ]]
}

@test "exits 1 and reports the mount when usage exceeds warning" {
  DISK_USAGE_INPUT="${FIXTURES}/df_warn.txt" run "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"WARNING  / is 85% full"* ]]
}

@test "exits 2 when any filesystem exceeds critical" {
  DISK_USAGE_INPUT="${FIXTURES}/df_crit.txt" run "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"CRITICAL / is 95% full"* ]]
}

@test "custom thresholds are respected" {
  DISK_USAGE_INPUT="${FIXTURES}/df_warn.txt" run "$SCRIPT" -w 90 -c 95
  [ "$status" -eq 0 ]
}

@test "rejects warning threshold higher than critical" {
  run "$SCRIPT" -w 95 -c 90
  [ "$status" -eq 2 ]
}
