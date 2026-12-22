#!/usr/bin/env bats

LIB_DIR="${BATS_TEST_DIRNAME}/../lib"
DISK_SCRIPT="${BATS_TEST_DIRNAME}/../scripts/monitoring/disk-usage-alert.sh"
FIXTURES="${BATS_TEST_DIRNAME}/fixtures"

setup() {
  # Stub curl: record the --data payload and the URL so tests can inspect
  # exactly what would have been sent. CURL_EXIT makes delivery fail.
  STUB_DIR="$(mktemp -d)"
  export CAPTURE="${STUB_DIR}/payload"
  cat > "${STUB_DIR}/curl" <<'STUB'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do
  case "$1" in
    --data) printf '%s' "$2" > "$CAPTURE"; shift 2 ;;
    *) url="$1"; shift ;;
  esac
done
printf '%s' "$url" > "${CAPTURE}.url"
exit "${CURL_EXIT:-0}"
STUB
  chmod +x "${STUB_DIR}/curl"
  PATH="${STUB_DIR}:${PATH}"
  export NOTIFY_WEBHOOK_URL="https://hooks.example.com/T000/B000"
  unset NOTIFY_FORMAT
}

teardown() {
  rm -rf "$STUB_DIR"
}

notify() {
  # shellcheck source=../lib/common.sh
  source "${LIB_DIR}/common.sh"
  # shellcheck source=../lib/notify.sh
  source "${LIB_DIR}/notify.sh"
  "$@"
}

@test "does nothing when NOTIFY_WEBHOOK_URL is unset" {
  unset NOTIFY_WEBHOOK_URL
  run notify notify_send critical "title" "body"
  [ "$status" -eq 0 ]
  [ ! -f "$CAPTURE" ]
}

@test "slack format sends a text field with severity, title and host" {
  run notify notify_send critical "Disk full" "/ is 95% full"
  [ "$status" -eq 0 ]
  jq -e '.text | startswith("*[CRITICAL] Disk full (")' "$CAPTURE"
  jq -e '.text | endswith("/ is 95% full")' "$CAPTURE"
  [ "$(cat "${CAPTURE}.url")" = "$NOTIFY_WEBHOOK_URL" ]
}

@test "discord format sends a content field" {
  NOTIFY_FORMAT=discord run notify notify_send warning "Cert" "expires soon"
  jq -e '.content | startswith("**[WARNING] Cert")' "$CAPTURE"
}

@test "json format sends structured fields" {
  NOTIFY_FORMAT=json run notify notify_send warning "Cert" "expires soon"
  jq -e '.severity == "warning" and .title == "Cert" and .message == "expires soon"' "$CAPTURE"
  jq -e '.timestamp | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")' "$CAPTURE"
}

@test "quotes, backslashes and newlines are escaped into valid JSON" {
  NOTIFY_FORMAT=json run notify notify_send critical 'say "hi"' $'line1\nC:\\path'
  jq -e '.title == "say \"hi\""' "$CAPTURE"
  jq -e '.message == "line1\nC:\\path"' "$CAPTURE"
}

@test "a failed delivery warns but does not fail the caller" {
  CURL_EXIT=22 run notify notify_send critical "title" "body"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Failed to deliver notification"* ]]
}

@test "unknown format is rejected without sending" {
  NOTIFY_FORMAT=teams run notify notify_send critical "title" "body"
  [ "$status" -eq 0 ]
  [ ! -f "$CAPTURE" ]
  [[ "$output" == *"Unknown NOTIFY_FORMAT"* ]]
}

@test "notify_exit_status maps exit codes to severity and skips success" {
  NOTIFY_FORMAT=json run notify notify_exit_status 0 "ok" "nothing"
  [ ! -f "$CAPTURE" ]
  NOTIFY_FORMAT=json run notify notify_exit_status 1 "warn" "a" "b"
  jq -e '.severity == "warning" and .message == "a\nb"' "$CAPTURE"
  NOTIFY_FORMAT=json run notify notify_exit_status 2 "crit" "c"
  jq -e '.severity == "critical"' "$CAPTURE"
}

@test "disk-usage-alert sends its problems and keeps its own exit code" {
  NOTIFY_FORMAT=json DISK_USAGE_INPUT="${FIXTURES}/df_crit.txt" run "$DISK_SCRIPT"
  [ "$status" -eq 2 ]
  jq -e '.severity == "critical"' "$CAPTURE"
  jq -e '.message | contains("CRITICAL / is 95% full") and contains("WARNING /data is 85% full")' "$CAPTURE"
}

@test "disk-usage-alert sends nothing when healthy" {
  DISK_USAGE_INPUT="${FIXTURES}/df_ok.txt" run "$DISK_SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -f "$CAPTURE" ]
}
