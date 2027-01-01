#!/usr/bin/env bash
#
# s3-dir-backup.sh - Archive a directory, upload it to S3 with a checksum,
# and verify the upload.
#
# Usage:
#   s3-dir-backup.sh -s SOURCE_DIR -b BUCKET [-n NAME] [-p PREFIX] [-x PATTERN]... [-c STORAGE_CLASS] [-d]
#
#   -s  directory to back up
#   -b  S3 bucket name
#   -n  backup name (default: basename of SOURCE_DIR)
#   -p  key prefix (default: backups/<hostname>)
#   -x  tar --exclude pattern, repeatable (e.g. -x '*.log' -x node_modules)
#   -c  S3 storage class (default: STANDARD_IA)
#   -d  dry run: build the archive and print the target keys, upload nothing
#
# Objects are written to:
#   s3://BUCKET/PREFIX/NAME/YYYY/MM/DD/NAME_YYYYMMDDTHHMMSSZ.tar.gz (+ .sha256)
#
# The script never deletes anything in S3. Retention is done with an S3
# lifecycle rule on PREFIX (see docs/s3-backup-lifecycle.json), which is
# cheaper and safer than deleting from a script.
#
# Exit codes: 0 success, 1 archive/upload/verification failed, 2 invalid usage

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "${SCRIPT_DIR}/../../lib/common.sh"
# shellcheck source=../../lib/notify.sh
source "${SCRIPT_DIR}/../../lib/notify.sh"

SOURCE=""
BUCKET=""
NAME=""
PREFIX=""
STORAGE_CLASS="STANDARD_IA"
DRY_RUN=false
EXCLUDES=()

usage() {
  sed -n '3,27p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

while getopts ":s:b:n:p:x:c:dh" opt; do
  case "$opt" in
    s) SOURCE="$OPTARG" ;;
    b) BUCKET="$OPTARG" ;;
    n) NAME="$OPTARG" ;;
    p) PREFIX="$OPTARG" ;;
    x) EXCLUDES+=("--exclude=$OPTARG") ;;
    c) STORAGE_CLASS="$OPTARG" ;;
    d) DRY_RUN=true ;;
    h) usage ;;
    *) usage ;;
  esac
done

[[ -n "$SOURCE" && -n "$BUCKET" ]] || { log_error "-s and -b are required"; usage; }
[[ -d "$SOURCE" && -r "$SOURCE" ]] || die "Source is not a readable directory: ${SOURCE}" 2
# S3 bucket naming rules: 3-63 chars, lowercase letters, digits, dots, hyphens.
[[ "$BUCKET" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] || die "Invalid S3 bucket name: ${BUCKET}" 2
case "$STORAGE_CLASS" in
  STANDARD|STANDARD_IA|ONEZONE_IA|INTELLIGENT_TIERING|GLACIER_IR) ;;
  *) die "Unsupported storage class for backups: ${STORAGE_CLASS}" 2 ;;
esac

SOURCE="$(cd "$SOURCE" && pwd)"
NAME="${NAME:-$(basename "$SOURCE")}"
[[ "$NAME" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "Invalid backup name: ${NAME}" 2
PREFIX="${PREFIX:-backups/$(hostname -s 2>/dev/null || hostname)}"
PREFIX="${PREFIX%/}"

WORK_DIR=""
cleanup() {
  [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] && rm -rf "$WORK_DIR"
  return 0
}
trap cleanup EXIT

fail() {
  log_error "$1"
  notify_send critical "S3 backup failed: ${NAME}" "$1"
  exit 1
}

main() {
  require_cmd tar sha256sum
  $DRY_RUN || require_cmd aws

  local stamp day key archive size checksum
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  day="$(date -u +%Y/%m/%d)"
  # Date-partitioned keys make backups easy to browse and let lifecycle
  # rules and IAM policies target a prefix.
  key="${PREFIX}/${NAME}/${day}/${NAME}_${stamp}.tar.gz"

  WORK_DIR="$(mktemp -d)"
  archive="${WORK_DIR}/$(basename "$key")"

  log_info "Archiving ${SOURCE}"
  # -C parent + basename stores relative paths (no leading /), so a restore
  # extracts where you run it instead of overwriting absolute paths.
  if ! tar -czf "$archive" "${EXCLUDES[@]}" -C "$(dirname "$SOURCE")" "$(basename "$SOURCE")"; then
    fail "Could not archive ${SOURCE}"
  fi
  gzip -t "$archive" || fail "Archive failed integrity check"

  size="$(stat -c %s "$archive")"
  checksum="$(sha256sum "$archive" | cut -d' ' -f1)"
  printf '%s  %s\n' "$checksum" "$(basename "$archive")" > "${archive}.sha256"

  if $DRY_RUN; then
    log_info "[dry run] would upload ${size} bytes to s3://${BUCKET}/${key}"
    log_info "[dry run] would upload checksum to s3://${BUCKET}/${key}.sha256"
    return 0
  fi

  log_info "Uploading ${size} bytes to s3://${BUCKET}/${key}"
  aws s3 cp --only-show-errors --sse AES256 --storage-class "$STORAGE_CLASS" \
      --metadata "sha256=${checksum}" "$archive" "s3://${BUCKET}/${key}" \
    || fail "Upload of ${key} failed"
  aws s3 cp --only-show-errors --sse AES256 \
      "${archive}.sha256" "s3://${BUCKET}/${key}.sha256" \
    || fail "Upload of checksum for ${key} failed"

  # Verify: the object S3 stored must be the same size as the local archive.
  local remote_size
  remote_size="$(aws s3api head-object --bucket "$BUCKET" --key "$key" \
                   --query ContentLength --output text 2>/dev/null)" \
    || fail "Could not read back s3://${BUCKET}/${key}"
  [[ "$remote_size" == "$size" ]] \
    || fail "Size mismatch for ${key}: local ${size} bytes, S3 ${remote_size} bytes"

  log_info "Backup verified: s3://${BUCKET}/${key} (${size} bytes, sha256 ${checksum:0:12}...)"
}

main
