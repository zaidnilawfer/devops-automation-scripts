#!/usr/bin/env bats

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/monitoring/http-health-check.sh"

setup() {
  # Stub curl so tests never touch the network.
  STUB_DIR="$(mktemp -d)"
  cat > "${STUB_DIR}/curl" <<'STUB'
#!/usr/bin/env bash
for arg in "$@"; do url="$arg"; done
case "$url" in
  *healthy*) echo "200 0.012" ;;
  *)         echo "503 0.034" ;;
esac
STUB
  chmod +x "${STUB_DIR}/curl"
  PATH="${STUB_DIR}:${PATH}"
}

teardown() {
  rm -rf "$STUB_DIR"
}

@test "shows usage and exits 2 with no URLs" {
  run "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "exits 0 when every endpoint returns the expected status" {
  run "$SCRIPT" -r 0 https://healthy.example.com
  [ "$status" -eq 0 ]
  [[ "$output" == *"UP"* ]]
}

@test "exits 1 when an endpoint is unhealthy" {
  run "$SCRIPT" -r 0 https://healthy.example.com https://broken.example.com
  [ "$status" -eq 1 ]
  [[ "$output" == *"DOWN  https://broken.example.com"* ]]
}

@test "reads URLs from a file and skips comments" {
  url_file="$(mktemp)"
  printf '# comment\nhttps://healthy.example.com\n\n' > "$url_file"
  run "$SCRIPT" -r 0 -f "$url_file"
  rm -f "$url_file"
  [ "$status" -eq 0 ]
  [[ "$output" == *"All 1 endpoint(s) healthy"* ]]
}

@test "rejects non-numeric timeout" {
  run "$SCRIPT" -t abc https://healthy.example.com
  [ "$status" -eq 2 ]
}
