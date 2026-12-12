#!/usr/bin/env bats

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/monitoring/ssl-cert-expiry.sh"

setup() {
  # Stub openssl: s_client echoes the host it was asked to connect to, and
  # x509 turns that host into a notAfter date. The number in the host name
  # sets the days until expiry, e.g. "in60.example.com" expires in 60 days
  # and "ago5.example.com" expired 5 days ago.
  STUB_DIR="$(mktemp -d)"
  cat > "${STUB_DIR}/openssl" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  s_client)
    while [[ $# -gt 0 ]]; do
      [[ "$1" == "-connect" ]] && { echo "CONNECT ${2%%:*}"; exit 0; }
      shift
    done
    ;;
  x509)
    read -r _ host
    case "$host" in
      in*)  offset="+${host#in}";  offset="${offset%%.*} days" ;;
      ago*) offset="-${host#ago}"; offset="${offset%%.*} days" ;;
      bad*) echo "notAfter=not-a-date"; exit 0 ;;
      *)    exit 1 ;;
    esac
    echo "notAfter=$(date -u -d "$offset 1 hour" '+%b %e %H:%M:%S %Y GMT')"
    ;;
esac
STUB
  chmod +x "${STUB_DIR}/openssl"
  PATH="${STUB_DIR}:${PATH}"
}

teardown() {
  rm -rf "$STUB_DIR"
}

@test "shows usage and exits 2 without hosts" {
  run "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "exits 0 when the certificate has plenty of time left" {
  run "$SCRIPT" in90.example.com
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK       in90.example.com:443 - 90 day(s) left"* ]]
}

@test "exits 1 inside the warning window" {
  run "$SCRIPT" in20.example.com
  [ "$status" -eq 1 ]
  [[ "$output" == *"WARNING  in20.example.com:443 - expires in 20 day(s)"* ]]
}

@test "exits 2 inside the critical window" {
  run "$SCRIPT" in3.example.com
  [ "$status" -eq 2 ]
  [[ "$output" == *"CRITICAL"* ]]
}

@test "reports expired certificates" {
  run "$SCRIPT" ago5.example.com
  [ "$status" -eq 2 ]
  [[ "$output" == *"EXPIRED  ago5.example.com:443 - expired 5 day(s) ago"* ]]
}

@test "the worst result decides the exit code across hosts" {
  run "$SCRIPT" in90.example.com in20.example.com
  [ "$status" -eq 1 ]
}

@test "custom port is used in the output" {
  run "$SCRIPT" in90.example.com:8443
  [[ "$output" == *"in90.example.com:8443"* ]]
}

@test "custom thresholds are respected" {
  run "$SCRIPT" -w 10 -c 5 in20.example.com
  [ "$status" -eq 0 ]
}

@test "unreachable host is an error" {
  run "$SCRIPT" unreachable.example.com
  [ "$status" -eq 2 ]
  [[ "$output" == *"could not retrieve certificate"* ]]
}

@test "unparseable expiry date is an error" {
  run "$SCRIPT" bad.example.com
  [ "$status" -eq 2 ]
  [[ "$output" == *"unparseable expiry date"* ]]
}

@test "reads hosts from a file and skips comments" {
  host_file="$(mktemp)"
  printf '# prod\nin90.example.com\n\nin60.example.com:8443\n' > "$host_file"
  run "$SCRIPT" -f "$host_file"
  rm -f "$host_file"
  [ "$status" -eq 0 ]
  [[ "$output" == *"in60.example.com:8443"* ]]
}

@test "rejects critical threshold not below warning" {
  run "$SCRIPT" -w 7 -c 7 in90.example.com
  [ "$status" -eq 2 ]
}
