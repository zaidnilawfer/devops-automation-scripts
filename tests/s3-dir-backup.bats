#!/usr/bin/env bats

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/backup/s3-dir-backup.sh"

setup() {
  STUB_DIR="$(mktemp -d)"
  export FAKE_S3="${STUB_DIR}/s3"
  mkdir -p "$FAKE_S3"
  # Stub aws CLI: "s3 cp" copies into FAKE_S3/<bucket>/<key> and logs its
  # arguments; "s3api head-object" reports the stored object's size.
  # AWS_FAIL=cp makes uploads fail; AWS_CORRUPT=1 stores a truncated object.
  cat > "${STUB_DIR}/aws" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_S3}/calls.log"
if [[ "$1 $2" == "s3 cp" ]]; then
  [[ "${AWS_FAIL:-}" == cp ]] && { echo "upload failed" >&2; exit 1; }
  src="${@: -2:1}"; dest="${@: -1}"
  path="${FAKE_S3}/${dest#s3://}"
  mkdir -p "$(dirname "$path")"
  if [[ "${AWS_CORRUPT:-0}" == 1 && "$dest" == *.tar.gz ]]; then
    head -c 10 "$src" > "$path"
  else
    cp "$src" "$path"
  fi
  exit 0
fi
if [[ "$1 $2" == "s3api head-object" ]]; then
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --bucket) bucket="$2"; shift 2 ;;
      --key) key="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  stat -c %s "${FAKE_S3}/${bucket}/${key}"
  exit 0
fi
exit 1
STUB
  chmod +x "${STUB_DIR}/aws"
  PATH="${STUB_DIR}:${PATH}"
  unset NOTIFY_WEBHOOK_URL

  SRC="${STUB_DIR}/app-data"
  mkdir -p "${SRC}/uploads" "${SRC}/cache"
  echo "ticket-1" > "${SRC}/uploads/a.txt"
  echo "debug noise" > "${SRC}/debug.log"
  echo "tmp" > "${SRC}/cache/x.bin"
}

teardown() {
  rm -rf "$STUB_DIR"
}

uploaded_archive() {
  find "${FAKE_S3}/my-backups" -name '*.tar.gz' | head -1
}

@test "uploads a date-partitioned archive and checksum, then verifies size" {
  run "$SCRIPT" -s "$SRC" -b my-backups -p backups/web01
  [ "$status" -eq 0 ]
  archive="$(uploaded_archive)"
  [[ "$archive" =~ my-backups/backups/web01/app-data/[0-9]{4}/[0-9]{2}/[0-9]{2}/app-data_[0-9]{8}T[0-9]{6}Z\.tar\.gz$ ]]
  [ -f "${archive}.sha256" ]
  (cd "$(dirname "$archive")" && sha256sum -c "$(basename "$archive").sha256")
  [[ "$output" == *"Backup verified"* ]]
}

@test "archive stores relative paths so a restore can't overwrite absolute ones" {
  run "$SCRIPT" -s "$SRC" -b my-backups
  tar -tzf "$(uploaded_archive)" | grep -q '^app-data/uploads/a.txt$'
  # Not `! tar ... | grep`: bats ignores a negated command's failure.
  [ -z "$(tar -tzf "$(uploaded_archive)" | grep '^/' || true)" ]
}

@test "exclude patterns are honoured" {
  run "$SCRIPT" -s "$SRC" -b my-backups -x '*.log' -x cache
  [ "$status" -eq 0 ]
  contents="$(tar -tzf "$(uploaded_archive)")"
  [[ "$contents" != *debug.log* ]]
  [[ "$contents" != *cache* ]]
  [[ "$contents" == *uploads/a.txt* ]]
}

@test "uploads are encrypted, tagged with a checksum and use the storage class" {
  run "$SCRIPT" -s "$SRC" -b my-backups -c GLACIER_IR
  grep -q -- "--sse AES256 --storage-class GLACIER_IR --metadata sha256=" "${FAKE_S3}/calls.log"
}

@test "dry run builds the archive but uploads nothing" {
  run "$SCRIPT" -s "$SRC" -b my-backups -d
  [ "$status" -eq 0 ]
  [[ "$output" == *"[dry run] would upload"* ]]
  [ ! -f "${FAKE_S3}/calls.log" ]
}

@test "failed upload exits 1" {
  AWS_FAIL=cp run "$SCRIPT" -s "$SRC" -b my-backups
  [ "$status" -eq 1 ]
  [[ "$output" == *"Upload of"*"failed"* ]]
}

@test "a truncated upload is caught by the size check" {
  AWS_CORRUPT=1 run "$SCRIPT" -s "$SRC" -b my-backups
  [ "$status" -eq 1 ]
  [[ "$output" == *"Size mismatch"* ]]
}

@test "temporary archive is removed after the run" {
  export TMPDIR="${STUB_DIR}/tmp"
  mkdir -p "$TMPDIR"
  run "$SCRIPT" -s "$SRC" -b my-backups
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "rejects invalid bucket names, missing source and unknown storage class" {
  run "$SCRIPT" -s "$SRC" -b "My_Bucket"
  [ "$status" -eq 2 ]
  run "$SCRIPT" -s /nonexistent -b my-backups
  [ "$status" -eq 2 ]
  run "$SCRIPT" -s "$SRC" -b my-backups -c DEEP_ARCHIVE
  [ "$status" -eq 2 ]
}
